import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../flow.dart';
import '../models/assessment_models.dart';
import '../models/joint_angle.dart';
import '../models/mobility_score.dart';
import '../painters/assessment_overlay_painter.dart';
import '../services/assessment_history_store.dart';
import '../services/framing_checker.dart';
import '../services/pose_camera_session.dart';
import '../services/rep_tracker.dart';
import '../services/voice_service.dart';
import '../theme/app_theme.dart';
import 'result_screen.dart';

/// [failed]: o teste terminou sem repetições válidas suficientes.
/// [pain]: a pessoa tocou em "Senti dor".
enum _Phase { capture, failed, pain, error }

class _Live {
  final ExtractedPoseData? pose;
  final FramingStatus framing;
  final int reps;
  final int attempts;

  /// Contagem regressiva da sustentação; null fora dela.
  final int? countdown;
  const _Live(this.pose, this.framing, this.reps,
      {this.attempts = 0, this.countdown});
}

/// Telas 2 e 3: "Passo 1 / 2" e "Passo 2 / 2". Card de demonstração em cima e
/// câmera ao vivo com os ângulos embaixo.
class AssessmentScreen extends StatefulWidget {
  final int testNumber;
  final AvaliacaoFluxo fluxo;
  const AssessmentScreen(
      {super.key,
      required this.testNumber,
      required this.fluxo});

  @override
  State<AssessmentScreen> createState() => _AssessmentScreenState();
}

class _AssessmentScreenState extends State<AssessmentScreen>
    with SingleTickerProviderStateMixin {
  static const Color _bg = Color(0xFF0B0B0B);

  static const String _failedMessage =
      'Não foi possível concluir o teste. Tente novamente.';
  static const String _painMessage =
      'Teste encerrado. Procure orientação de um profissional.';
  static const Color _blue = Color(0xFF1E9BE0);
  static const double _radius = 24;

  static const Map<String, String> _demoAssets = {
    'abducao_ombro': 'assets/images/abducao.png',
    'agachamento_perfil_dir': 'assets/images/agachamento.png',
  };

  /// Tempo que um problema de enquadramento precisa persistir para ser avisado.
  static const double _warnDelay = 0.35;

  /// Os avisos são só por voz: intervalo mínimo entre problemas diferentes e
  /// para repetir o mesmo problema.
  static const double _warnGap = 3;
  static const double _warnRepeat = 10;
  double _lastWarnAt = -_warnRepeat;
  FramingIssue? _lastSpokenIssue;

  late final AnimationController _pulse;
  FramingStatus? _held;
  double? _badSince;
  FramingIssue? _lastHapticIssue;
  final VoiceService _voice = VoiceService();

  /// Tempo contínuo dentro do enquadramento antes de iniciar a contagem.
  static const double _lockSeconds = 1.5;

  /// Tolerância para saídas momentâneas do enquadramento durante a captura.
  static const double _graceSeconds = 0.8;

  late final PoseCameraSession _camera;
  final Stopwatch _clock = Stopwatch()..start();
  final ValueNotifier<_Live> _live = ValueNotifier(const _Live(
      null,
      FramingStatus(
          isInside: false,
          issue: FramingIssue.noPerson,
          message: 'Aguardando detecção.'),
      0));

  _Phase _phase = _Phase.capture;
  String _error = '';
  bool _previewReady = false;
  int _movementIndex = 0;
  late RepTracker _tracker;
  final List<MovementResult> _results = [];

  /// Motores que processaram os quadros usados na medição.
  final Set<String> _engines = {};
  bool _saving = false;

  /// A fala de encerramento continua depois que a tela fecha.
  bool _keepSpeaking = false;

  /// Último número da contagem já falado.
  int? _spokenCountdown;

  /// Pedir a posição de novo quando a pessoa voltar ao início.
  bool _promptPending = false;

  double? _insideSince;
  double? _outsideSince;
  bool _locked = false;

  /// Tamanho do card da câmera (usado no mapeamento dos pontos de pose).
  Size _screen = const Size(360, 400);

  MovementSpec get _spec => kProtocolMovements[_movementIndex];

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700))
      ..repeat(reverse: true);
    _tracker = RepTracker(_spec);
    _camera = PoseCameraSession(
        onPose: _onPose,
        screenSize: () => _screen,
        onEmptyFrame: () {
          if (_locked && _phase == _Phase.capture) _tracker.discardFrame();
        });
    _camera.paused = true;
    _startCamera();
    _voice.speak(_spec.voiceGuide);
  }

  Future<void> _startCamera() async {
    final err = await _camera.start(onPreviewReady: () {
      if (!mounted) return;
      setState(() => _previewReady = true);
    });
    if (!mounted || _phase == _Phase.pain) return;
    if (err != null) {
      setState(() {
        _error = err;
        _phase = _Phase.error;
      });
    } else {
      _beginCapture();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _camera.dispose();
    _live.dispose();
    if (!_keepSpeaking) _voice.stop();
    super.dispose();
  }

  void _beginCapture() {
    _tracker = RepTracker(_spec);
    _insideSince = null;
    _outsideSince = null;
    _locked = false;
    _held = null;
    _badSince = null;
    _spokenCountdown = null;
    _promptPending = false;
    _camera.poseService.resetSmoothing();
    _camera.onlySide = switch (_spec.view) {
      CaptureView.frontal => null,
      CaptureView.profileRight => 'RIGHT',
      CaptureView.profileLeft => 'LEFT',
    };
    _camera.paused = false;
    _live.value = _Live(null, _live.value.framing, 0);
    setState(() => _phase = _Phase.capture);
  }

  void _onPose(ExtractedPoseData? pose) {
    if (!mounted || _phase != _Phase.capture) return;
    final t = _clock.elapsedMilliseconds / 1000.0;
    final raw = FramingChecker.evaluate(pose, _screen, _spec.view,
        wasInside: _held?.isInside ?? false);

    // No pico, o corpo encolhe e o tronco inclina: distância e orientação não
    // valem durante uma tentativa. Corpo cortado ou ausente continua valendo.
    final tolerated = _tracker.isAttempting &&
        (raw.issue == FramingIssue.tooFar ||
            raw.issue == FramingIssue.offCenter ||
            raw.issue == FramingIssue.wrongOrientation);

    // Debounce: um problema só vira aviso se persistir; evita piscar a cada quadro.
    FramingStatus framing = tolerated
        ? const FramingStatus(
            isInside: true, issue: null, message: 'Enquadramento correto.')
        : raw;
    if (framing.isInside) {
      _badSince = null;
      _held = framing;
    } else {
      _badSince ??= t;
      final held = _held;
      if (held != null && held.isInside && t - _badSince! < _warnDelay) {
        framing = held;
      } else {
        _held = raw;
      }
    }
    if (!framing.isInside) {
      if (framing.issue != _lastHapticIssue) HapticFeedback.lightImpact();
      final wait =
          framing.issue != _lastSpokenIssue ? _warnGap : _warnRepeat;
      // Não enfileira durante outra fala: evita aviso atrasado.
      if (!_voice.isSpeaking && t - _lastWarnAt >= wait) {
        _lastWarnAt = t;
        _lastSpokenIssue = framing.issue;
        _voice.speak(framing.message);
      }
    }
    _lastHapticIssue = framing.isInside ? null : framing.issue;

    if (framing.isInside) {
      _outsideSince = null;
      _insideSince ??= t;
      if (!_locked && t - _insideSince! >= _lockSeconds) {
        _locked = true;
        HapticFeedback.selectionClick();
        _voice.speak('Pode começar. ${_spec.holdPrompt}', interrupt: false);
      }
    } else {
      _insideSince = null;
      _outsideSince ??= t;
      if (_locked && t - _outsideSince! > _graceSeconds) {
        _locked = false;
        _tracker.cancelActive();
        _spokenCountdown = null;
      }
    }

    if (_locked && pose == null) _tracker.discardFrame();
    if (_locked && pose != null) {
      final angles = <String, double>{
        for (final e in pose.angles.entries)
          if (e.value.isValid && e.value.angle != null) e.key: e.value.angle!
      };
      final confidences = <String, double>{
        for (final e in pose.angles.entries)
          if (e.value.isValid && e.value.confidence != null)
            e.key: e.value.confidence!
      };
      _engines.add(_camera.lastEngine);
      final broken = _tracker.brokenAttempts;
      if (_tracker.update(angles, t, confidences: confidences)) {
        HapticFeedback.mediumImpact();
        if (!_tracker.isComplete) {
          _voice.speak('${_tracker.reps.length} de ${_spec.repetitions}. '
              '${_spec.releasePrompt}');
          _promptPending = true;
        }
      } else if (_tracker.brokenAttempts > broken && !_tracker.isComplete) {
        _voice.speak('Não valeu. ${_spec.holdPrompt}');
        _promptPending = false;
      } else if (_promptPending && _tracker.phase == RepPhase.rest) {
        _promptPending = false;
        _voice.speak(_spec.holdPrompt, interrupt: false);
      }
      final countdown = _tracker.countdown;
      if (countdown != null && countdown != _spokenCountdown) {
        _voice.speak('$countdown');
      }
      _spokenCountdown = countdown;
    }

    _live.value = _Live(pose, framing, _tracker.reps.length,
        attempts: _tracker.attempts, countdown: _tracker.countdown);

    // Também termina quando a última tentativa é descartada.
    if (_tracker.isComplete) {
      if (_tracker.isValid) {
        _finishMovement();
      } else {
        _failMovement();
      }
    }
  }

  /// Nada deste movimento é guardado; ele pode ser refeito.
  void _failMovement() {
    _camera.paused = true;
    _voice.speak(_failedMessage);
    setState(() => _phase = _Phase.failed);
  }

  void _retryMovement() {
    _voice.speak(_spec.voiceGuide);
    _beginCapture();
  }

  /// Encerra na hora, sem confirmação e sem salvar a avaliação.
  void _reportPain() {
    if (_saving || _phase != _Phase.capture) return;
    _camera.paused = true;
    _results.clear();
    _keepSpeaking = true;
    _voice.speak(_painMessage);
    setState(() => _phase = _Phase.pain);
  }

  /// Guarda o resultado e segue direto para o próximo passo, sem pausa.
  void _finishMovement() {
    _camera.paused = true;
    _results.add(_tracker.toResult());
    if (_movementIndex < kProtocolMovements.length - 1) {
      _movementIndex++;
      _voice.speak('Próximo. ${_spec.voiceGuide}');
      _beginCapture();
    } else {
      _keepSpeaking = true;
      _voice.speak('Teste concluído.');
      _save();
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final record = AssessmentRecord(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      createdAt: DateTime.now(),
      testNumber: widget.testNumber,
      movements: List.of(_results),
      engine: _engines.join(' + '),
      idade: widget.fluxo.perfil?.idade,
      pesoKg: widget.fluxo.perfil?.pesoKg,
      reference: widget.fluxo.perfil?.referencia ??
          MobilityReference.standard,
    );
    await AssessmentHistoryStore().add(record);
    widget.fluxo.resultado = record;
    if (!mounted) return;
    if (widget.fluxo.mostrarResultado) {
      Navigator.of(context).pushReplacement(flowRoute(
          (_) => ResultScreen(record: record, fluxo: widget.fluxo)));
    } else {
      exitFlow(context);
    }
  }

  Future<bool> _confirmExit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Encerrar avaliação?'),
        content: const Text(
            'Os dados desta avaliação ainda não foram salvos e serão descartados.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Continuar')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Encerrar')),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _exit() async {
    if (_phase != _Phase.capture || await _confirmExit()) {
      if (mounted) exitFlow(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          title: const Text('Mobilidade'),
          leading: IconButton(
              icon: const Icon(Icons.arrow_back), onPressed: _exit),
        ),
        body: switch (_phase) {
          _Phase.capture => _buildStep(),
          _Phase.failed => _buildMessage(
              title: 'Teste não concluído',
              message: _failedMessage,
              actions: [
                FilledButton(
                    onPressed: _retryMovement,
                    child: const Text('Tentar novamente')),
                const SizedBox(height: 8),
                OutlinedButton(
                    onPressed: () => exitFlow(context),
                    child: const Text('Sair sem salvar')),
              ],
            ),
          _Phase.pain => _buildMessage(
              title: 'Senti dor',
              message: _painMessage,
              actions: [
                FilledButton(
                    onPressed: () => exitFlow(context),
                    child: const Text('Voltar')),
              ],
            ),
          _Phase.error => _buildMessage(
              title: 'Câmera indisponível',
              message: _error,
              actions: [
                OutlinedButton(
                    onPressed: () => exitFlow(context),
                    child: const Text('Voltar')),
              ],
            ),
        },
      ),
    );
  }

  Widget _buildMessage({
    required String title,
    required String message,
    required List<Widget> actions,
  }) =>
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(message, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 24),
              ...actions,
            ],
          ),
        ),
      );

  Widget _buildStep() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
        child: Column(
          children: [
            _stepHeader(),
            const SizedBox(height: 10),
            Expanded(child: _demoCard()),
            const SizedBox(height: 12),
            Expanded(child: _cameraCard()),
            const SizedBox(height: 10),
            _painButton(),
          ],
        ),
      ),
    );
  }

  Widget _stepHeader() {
    final total = kProtocolMovements.length;
    return Row(children: [
      Text.rich(
        TextSpan(children: [
          const TextSpan(text: 'Passo '),
          TextSpan(
              text: '${_movementIndex + 1}',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          TextSpan(text: ' / $total', style: const TextStyle(fontSize: 13)),
        ]),
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      const SizedBox(width: 12),
      for (var i = 0; i < total; i++)
        Container(
          width: 22,
          height: 5,
          margin: const EdgeInsets.only(right: 4),
          decoration: BoxDecoration(
            color: i <= _movementIndex ? Colors.white : Colors.white30,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      const Spacer(),
      if (_camera.cameras.length > 1)
        GestureDetector(
          onTap: _switchCamera,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
                color: _blue, borderRadius: BorderRadius.circular(5)),
            child: const Icon(Icons.cameraswitch_outlined,
                size: 15, color: Colors.white),
          ),
        ),
    ]);
  }

  Widget _demoCard() {
    final asset = _demoAssets[_spec.id];
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(_radius)),
      clipBehavior: Clip.antiAlias,
      child: asset == null
          ? const SizedBox.shrink()
          : Image.asset(asset, package: kPackage, fit: BoxFit.contain),
    );
  }

  Future<void> _switchCamera() async {
    if (!mounted) return;
    setState(() => _previewReady = false);
    await _camera.switchCamera(onPreviewReady: () {
      if (mounted) setState(() => _previewReady = true);
    });
    if (mounted && _camera.isPreviewReady && !_previewReady) {
      setState(() => _previewReady = true);
    }
  }

  Widget _cameraCard() {
    final showPreview = _previewReady && _camera.isPreviewReady;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_radius),
      child: LayoutBuilder(builder: (context, c) {
        _screen = Size(c.maxWidth, c.maxHeight);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            if (showPreview) ...[
              RepaintBoundary(child: _camera.buildPreview(_screen)),
              AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) => ValueListenableBuilder<_Live>(
                  valueListenable: _live,
                  builder: (context, live, _) => CustomPaint(
                    painter: AssessmentOverlayPainter(
                      pose: live.pose,
                      trackedJoints: _spec.joints,
                      framingOk: live.framing.isInside,
                      alertColor: _alertColor(live.framing.issue),
                      pulse: _pulse.value,
                    ),
                  ),
                ),
              ),
              ValueListenableBuilder<_Live>(
                valueListenable: _live,
                builder: (_, live, __) => live.countdown == null
                    ? const SizedBox.shrink()
                    : _holdCountdown(live.countdown!),
              ),
              Positioned(
                left: 12,
                bottom: 12,
                child: ValueListenableBuilder<_Live>(
                  valueListenable: _live,
                  builder: (_, live, __) => _repChip(live),
                ),
              ),
            ] else
              _buildCameraLoading(),
          ],
        );
      }),
    );
  }

  Widget _buildCameraLoading() => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 12),
            Text(
              'Iniciando câmera...',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );

  Widget _holdCountdown(int value) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
          decoration: BoxDecoration(
              color: Colors.black54, borderRadius: BorderRadius.circular(24)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Segure',
                  style: TextStyle(color: Colors.white, fontSize: 20)),
              Text('$value',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 96,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
        ),
      );

  Widget _painButton() => SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
              backgroundColor: AppColors.error, foregroundColor: Colors.white),
          onPressed: _reportPain,
          icon: const Icon(Icons.pan_tool_outlined, size: 20),
          label: const Text('Senti dor',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      );

  Widget _repChip(_Live live) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
            color: Colors.black54, borderRadius: BorderRadius.circular(20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${live.reps} / ${_spec.repetitions}',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 56,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()])),
            Text(
                'Tentativa '
                '${math.min(live.attempts + 1, RepTracker.maxAttempts)}'
                ' de ${RepTracker.maxAttempts}',
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ],
        ),
      );

  /// Alertas usam sempre o vermelho da identidade visual.
  Color _alertColor(FramingIssue? issue) => AppColors.error;

}
