import '../models/assessment_models.dart';

/// - [rest]: posição inicial, esperando uma tentativa.
/// - [active]: dentro da zona de pico, ainda se movendo.
/// - [holding]: parado no pico, com a contagem em andamento.
/// - [returning]: tentativa encerrada (contada ou não); falta voltar ao início.
enum RepPhase { rest, active, holding, returning }

/// Detecta repetições por histerese sobre um ângulo "condutor". Cada uma só
/// conta se o pico for sustentado por [holdSeconds]; o valor registrado de cada
/// articulação é a mediana dessa janela.
///
/// - Abdução de ombro: condutor = média dos ombros (sobe de ~20° até ~150°+).
/// - Agachamento: condutor = joelho do lado visível (desce de ~170° até ~100°).
class RepTracker {
  final MovementSpec spec;
  final List<RepMeasurement> reps = [];
  RepPhase phase = RepPhase.rest;

  /// Tentativas encerradas sem sustentar o pico até o fim.
  int brokenAttempts = 0;

  /// O teste termina ao completar as repetições do movimento ou ao usar
  /// [maxAttempts] tentativas; é válido com pelo menos [minValidReps].
  static const int maxAttempts = 5;
  static const int minValidReps = 2;

  Map<String, double> _peakRest = const {};

  // Condutor em torno do qual o movimento está parado, e desde quando.
  double? _anchor;
  double _anchorSince = 0;

  // Janela de sustentação.
  double _holdSince = 0;
  double _lastSampleAt = 0;
  double? _leftSince;
  double _holdProgress = 0;
  final List<Map<String, double>> _holdAngles = [];
  final List<Map<String, double>> _holdConfidences = [];

  // Últimos quadros em repouso: linha de base "em pé" de cada articulação.
  final List<Map<String, double>> _restFrames = [];
  static const int restWindow = 30;

  // Extremos desde o fim da repetição anterior (inclui a fase de repouso).
  final Map<String, double> _min = {};
  final Map<String, double> _max = {};

  int processedFrames = 0;
  int discardedFrames = 0;

  /// Duração da sustentação exigida.
  static const double holdSeconds = 2.0;

  /// Para começar a contar, o condutor precisa variar no máximo [settleDegrees]
  /// durante [settleSeconds].
  static const double settleDegrees = 5.0;
  static const double settleSeconds = 0.4;

  /// Variação aceita durante a sustentação. Voltar mais que isso em direção ao
  /// início é sair da posição; ir mais fundo reinicia a contagem.
  static const double holdToleranceDegrees = 10.0;

  /// Tempo fora da tolerância que caracteriza a saída (ignora quadros isolados).
  static const double leaveSeconds = 0.25;

  /// Maior intervalo sem leitura aceito durante a sustentação.
  static const double maxGapSeconds = 0.5;

  // Abdução: a tentativa começa quando o condutor passa de [abductionPeak] e
  // termina quando volta abaixo de [abductionRest].
  static const double abductionPeak = 70.0;
  static const double abductionRest = 45.0;
  // Agachamento: começa com o joelho abaixo de [squatPeak] e termina acima de
  // [squatRest].
  static const double squatPeak = 130.0;
  static const double squatRest = 155.0;

  RepTracker(this.spec);

  /// Tentativas encerradas, válidas ou não.
  int get attempts => reps.length + brokenAttempts;

  bool get isComplete =>
      reps.length >= spec.repetitions || attempts >= maxAttempts;

  bool get isValid => reps.length >= minValidReps;
  bool get isAbduction => spec.view == CaptureView.frontal;

  /// Há uma tentativa em andamento (descendo, subindo os braços ou segurando).
  bool get isAttempting =>
      phase == RepPhase.active || phase == RepPhase.holding;

  /// Número da contagem regressiva (3, 2, 1); null fora da sustentação.
  int? get countdown => phase == RepPhase.holding
      ? (3 - (_holdProgress * 3).floor()).clamp(1, 3)
      : null;

  double? driver(Map<String, double> a) {
    if (isAbduction) {
      final l = a['ombro_esq'];
      final r = a['ombro_dir'];
      if (l == null || r == null) return null;
      return (l + r) / 2;
    }
    return a[spec.view == CaptureView.profileLeft ? 'joelho_esq' : 'joelho_dir'];
  }

  /// Processa um quadro. Retorna true quando uma repetição acabou de ser contada.
  bool update(Map<String, double> angles, double t,
      {Map<String, double> confidences = const {}}) {
    if (isComplete) return false;
    processedFrames++;
    final d = driver(angles);
    if (d == null) {
      discardedFrames++;
      return false;
    }
    for (final e in _filtered(angles).entries) {
      final low = _min[e.key], high = _max[e.key];
      if (low == null || e.value < low) _min[e.key] = e.value;
      if (high == null || e.value > high) _max[e.key] = e.value;
    }

    final bool reachedPeakZone = isAbduction ? d >= abductionPeak : d <= squatPeak;
    final bool backToRest = isAbduction ? d <= abductionRest : d >= squatRest;

    if (backToRest) {
      _restFrames.add(_filtered(angles));
      if (_restFrames.length > restWindow) _restFrames.removeAt(0);
    }

    switch (phase) {
      case RepPhase.rest:
        if (reachedPeakZone) {
          phase = RepPhase.active;
          _peakRest = _restBaseline();
          _settle(d, t);
        }
      case RepPhase.active:
        if (backToRest) {
          // Voltou sem ter segurado.
          brokenAttempts++;
          _endCycle();
        } else if ((d - _anchor!).abs() > settleDegrees) {
          _settle(d, t);
        } else if (reachedPeakZone && t - _anchorSince >= settleSeconds) {
          phase = RepPhase.holding;
          _holdSince = t;
          _holdProgress = 0;
          _leftSince = null;
          _holdAngles.clear();
          _holdConfidences.clear();
          _sample(angles, confidences, t);
        }
      case RepPhase.holding:
        // Positivo: voltando em direção ao início.
        final back = isAbduction ? _anchor! - d : d - _anchor!;
        if (t - _lastSampleAt > maxGapSeconds) {
          _break(backToRest);
        } else if (back > holdToleranceDegrees) {
          _leftSince ??= t;
          if (backToRest || t - _leftSince! >= leaveSeconds) _break(backToRest);
        } else if (back < -holdToleranceDegrees) {
          // Foi mais fundo: espera parar de novo e reinicia a contagem.
          phase = RepPhase.active;
          _settle(d, t);
        } else {
          _leftSince = null;
          _sample(angles, confidences, t);
          _holdProgress = ((t - _holdSince) / holdSeconds).clamp(0.0, 1.0);
          if (t - _holdSince >= holdSeconds) {
            _register();
            return true;
          }
        }
      case RepPhase.returning:
        if (backToRest) _endCycle();
    }
    return false;
  }

  void _settle(double d, double t) {
    _anchor = d;
    _anchorSince = t;
  }

  void _sample(Map<String, double> angles, Map<String, double> confidences,
      double t) {
    _lastSampleAt = t;
    _holdAngles.add(_filtered(angles));
    _holdConfidences.add(_filtered(confidences));
  }

  void _break(bool backToRest) {
    brokenAttempts++;
    if (backToRest) {
      _endCycle();
    } else {
      phase = RepPhase.returning;
    }
  }

  void _register() {
    reps.add(RepMeasurement(
        index: reps.length + 1,
        angles: _median(_holdAngles),
        minAngles: Map<String, double>.of(_min),
        maxAngles: Map<String, double>.of(_max),
        confidences: _median(_holdConfidences),
        restAngles: _peakRest));
    phase = RepPhase.returning;
  }

  void _endCycle() {
    phase = RepPhase.rest;
    _anchor = null;
    _min.clear();
    _max.clear();
  }

  /// Quadro sem pessoa detectada durante a captura.
  void discardFrame() {
    if (isComplete) return;
    processedFrames++;
    discardedFrames++;
  }

  /// Interrompe uma tentativa em curso (ex.: usuário saiu do enquadramento).
  /// Ela é descartada e conta entre as tentativas.
  void cancelActive() {
    if (isAttempting) brokenAttempts++;
    _endCycle();
    _restFrames.clear();
  }

  /// Mediana por articulação dos quadros em repouso (resiste a ruído).
  Map<String, double> _restBaseline() => _median(_restFrames);

  Map<String, double> _median(List<Map<String, double>> frames) {
    final out = <String, double>{};
    for (final key in spec.joints) {
      final v = [for (final f in frames) if (f[key] != null) f[key]!]..sort();
      if (v.isNotEmpty) out[key] = (v[(v.length - 1) ~/ 2] + v[v.length ~/ 2]) / 2;
    }
    return out;
  }

  Map<String, double> _filtered(Map<String, double> a) =>
      {for (final k in spec.joints) if (a[k] != null) k: a[k]!};

  MovementResult toResult() => MovementResult(
      movementId: spec.id,
      reps: List.unmodifiable(reps),
      processedFrames: processedFrames,
      discardedFrames: discardedFrames);
}
