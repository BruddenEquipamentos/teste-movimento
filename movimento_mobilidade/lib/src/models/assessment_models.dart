import 'dart:math';

import 'mobility_score.dart';

/// Vista da câmera exigida para o movimento.
enum CaptureView { frontal, profileLeft, profileRight }

/// Articulações avaliadas (chaves usadas pelo PoseDetectorService).
const List<String> kFrontalJoints = [
  'ombro_esq',
  'ombro_dir',
  'quadril_esq',
  'quadril_dir',
  'joelho_esq',
  'joelho_dir',
];

const List<String> kLeftJoints = [
  'ombro_esq',
  'quadril_esq',
  'joelho_esq',
];

const List<String> kRightJoints = [
  'ombro_dir',
  'quadril_dir',
  'joelho_dir',
];

/// Agachamento de perfil: lado direito mais a inclinação da coluna (tronco).
const List<String> kSquatJoints = [
  ...kRightJoints,
  'coluna',
];

String jointLabel(String key) {
  if (key == 'coluna') return 'Coluna';
  final side = key.endsWith('_esq') ? 'esquerdo' : 'direito';
  final base = key.replaceAll(RegExp(r'_(esq|dir)$'), '');
  switch (base) {
    case 'ombro':
      return 'Ombro $side';
    case 'quadril':
      return 'Quadril $side';
    case 'joelho':
      return 'Joelho $side';
  }
  return key;
}

/// Definição estática de um movimento do protocolo.
class MovementSpec {
  final String id;
  final String title;
  final String viewLabel;
  final CaptureView view;
  final String instruction;

  /// Orientação falada: posição inicial, execução correta e erros a evitar.
  final String voiceGuide;

  /// Pedido falado antes de cada repetição.
  final String holdPrompt;

  /// Aviso falado quando a repetição é contada.
  final String releasePrompt;
  final int repetitions;
  final List<String> joints;

  const MovementSpec({
    required this.id,
    required this.title,
    required this.viewLabel,
    required this.view,
    required this.instruction,
    required this.voiceGuide,
    required this.holdPrompt,
    required this.releasePrompt,
    required this.joints,
    this.repetitions = 3,
  });
}

const List<MovementSpec> kProtocolMovements = [
  MovementSpec(
    id: 'abducao_ombro',
    title: 'Abdução de ombro',
    viewLabel: 'De frente para a câmera',
    view: CaptureView.frontal,
    instruction:
        'Se posicione de frente para o celular e levante os braços acima da '
        'cabeça, mantendo o braço esticado e movimentando apenas o ombro. '
        'Realize 3 repetições.',
    voiceGuide:
        'Fique de frente. Braços esticados, subindo pelos lados.',
    holdPrompt: 'Levante ao máximo e segure.',
    releasePrompt: 'Pode baixar.',
    joints: kFrontalJoints,
  ),
  MovementSpec(
    id: 'agachamento_perfil_dir',
    title: 'Agachamento, perfil direito',
    viewLabel: 'Lado direito voltado para a câmera',
    view: CaptureView.profileRight,
    instruction:
        'Se posicione de perfil, com o lado direito para a câmera, e agache o '
        'máximo que conseguir, tentando não tirar o calcanhar do chão. '
        'Realize 3 repetições.',
    voiceGuide:
        'Lado direito para a câmera. Calcanhares no chão.',
    holdPrompt: 'Agache ao máximo e segure.',
    releasePrompt: 'Pode subir.',
    joints: kSquatJoints,
  ),
];

MovementSpec? movementSpecById(String id) {
  for (final m in kProtocolMovements) {
    if (m.id == id) return m;
  }
  return null;
}

/// Ângulos (graus) de uma repetição: valor sustentado no pico, mínimo e máximo
/// observados durante a repetição e confiança dos pontos na sustentação (quando
/// informada). Registros antigos guardam o valor do instante de pico.
class RepMeasurement {
  final int index;
  final Map<String, double> angles;
  final Map<String, double> minAngles;
  final Map<String, double> maxAngles;
  final Map<String, double> confidences;

  /// Ângulos em repouso (em pé) imediatamente antes da repetição.
  final Map<String, double> restAngles;

  const RepMeasurement({
    required this.index,
    required this.angles,
    this.restAngles = const {},
    this.minAngles = const {},
    this.maxAngles = const {},
    this.confidences = const {},
  });

  Map<String, dynamic> toJson() => {
        'index': index,
        'angles': angles,
        'minAngles': minAngles,
        'maxAngles': maxAngles,
        'confidences': confidences,
        'restAngles': restAngles,
      };

  /// Registros antigos não têm mín./máx./confiança/repouso: ficam vazios.
  factory RepMeasurement.fromJson(Map<String, dynamic> j) {
    Map<String, double> read(String key) => ((j[key] as Map?) ?? const {})
        .map((k, v) => MapEntry(k as String, (v as num).toDouble()));
    return RepMeasurement(
      index: (j['index'] as num).toInt(),
      angles: read('angles'),
      minAngles: read('minAngles'),
      maxAngles: read('maxAngles'),
      confidences: read('confidences'),
      restAngles: read('restAngles'),
    );
  }
}

class MovementResult {
  final String movementId;
  final List<RepMeasurement> reps;

  /// Quadros analisados durante a captura e quantos foram descartados por não
  /// permitirem medir a articulação de referência (RF06). Null em registros antigos.
  final int? processedFrames;
  final int? discardedFrames;

  const MovementResult({
    required this.movementId,
    required this.reps,
    this.processedFrames,
    this.discardedFrames,
  });

  MovementSpec? get spec => movementSpecById(movementId);

  /// Média por articulação, considerando apenas repetições com leitura válida.
  Map<String, double> get averages {
    final out = <String, double>{};
    for (final key in _jointKeys) {
      final v = _values(key);
      if (v.isNotEmpty) out[key] = _round(v.reduce((a, b) => a + b) / v.length);
    }
    return out;
  }

  /// Desvio padrão amostral por articulação (precisa de 2+ repetições).
  Map<String, double> get deviations {
    final out = <String, double>{};
    for (final key in _jointKeys) {
      final v = _values(key);
      if (v.length >= 2) out[key] = _round(stdDev(v));
    }
    return out;
  }

  Iterable<String> get _jointKeys {
    final spec = this.spec;
    if (spec != null) return spec.joints;
    return reps.expand((r) => r.angles.keys).toSet();
  }

  List<double> _values(String key) =>
      [for (final r in reps) if (r.angles[key] != null) r.angles[key]!];

  Map<String, dynamic> toJson() => {
        'movementId': movementId,
        'reps': reps.map((r) => r.toJson()).toList(),
        'processedFrames': processedFrames,
        'discardedFrames': discardedFrames,
      };

  factory MovementResult.fromJson(Map<String, dynamic> j) => MovementResult(
        movementId: j['movementId'] as String,
        reps: (j['reps'] as List)
            .map((e) => RepMeasurement.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        processedFrames: (j['processedFrames'] as num?)?.toInt(),
        discardedFrames: (j['discardedFrames'] as num?)?.toInt(),
      );
}

/// Uma avaliação completa (3 movimentos) salva no histórico.
class AssessmentRecord {
  final String id;
  final DateTime createdAt;
  final int testNumber;
  final int? idade;
  final double? pesoKg;
  /// Motor(es) de pose que processaram os quadros medidos.
  final String engine;
  final List<MovementResult> movements;

  /// Referência do perfil usada no score; fica gravada para o histórico não
  /// mudar quando a tabela de referências mudar.
  final MobilityReference reference;

  const AssessmentRecord({
    required this.id,
    required this.createdAt,
    required this.testNumber,
    required this.movements,
    this.idade,
    this.pesoKg,
    this.reference = MobilityReference.standard,
    this.engine = unknownEngine,
  });

  static const String unknownEngine = 'Não informado';

  /// Textos que versões anteriores gravavam em toda avaliação, qualquer que
  /// fosse o motor usado.
  static const Set<String> _unreliableEngines = {
    'Google ML Kit Pose Detection (base)',
    'Google ML Kit Pose Detection',
  };

  static String _readEngine(String? stored) =>
      stored == null || _unreliableEngines.contains(stored)
          ? unknownEngine
          : stored;

  /// Análise completa: score, e por articulação amplitude, repetições, desvio,
  /// referência, nota e faixa, além da assimetria dos ombros.
  MobilityScore get analysis => MobilityScore.fromRecord(this);

  /// Medidas e análise em tipos JSON, para o app enviar ou gravar. É calculada
  /// na hora; o histórico guarda só as medidas ([toJson]).
  Map<String, dynamic> toResultJson() => {
        ...toJson(),
        'movements': [
          for (final m in movements)
            {...m.toJson(), 'averages': m.averages, 'deviations': m.deviations}
        ],
        'analysis': analysis.toJson(),
      };

  MovementResult? movement(String id) {
    for (final m in movements) {
      if (m.movementId == id) return m;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'testNumber': testNumber,
        if (idade != null) 'idade': idade,
        if (pesoKg != null) 'pesoKg': pesoKg,
        'engine': engine,
        'movements': movements.map((m) => m.toJson()).toList(),
        'reference': reference.toJson(),
      };

  factory AssessmentRecord.fromJson(Map<String, dynamic> j) => AssessmentRecord(
        id: j['id'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        testNumber: (j['testNumber'] as num).toInt(),
        idade: (j['idade'] as num?)?.toInt(),
        pesoKg: (j['pesoKg'] as num?)?.toDouble(),
        engine: _readEngine(j['engine'] as String?),
        movements: (j['movements'] as List)
            .map((e) => MovementResult.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        reference: j['reference'] == null
            ? MobilityReference.illustrative
            : MobilityReference.fromJson(
                Map<String, dynamic>.from(j['reference'] as Map)),
      );
}

double stdDev(List<double> v) {
  if (v.length < 2) return 0;
  final mean = v.reduce((a, b) => a + b) / v.length;
  final ss = v.fold<double>(0, (s, x) => s + (x - mean) * (x - mean));
  return sqrt(ss / (v.length - 1));
}

double _round(double x) => (x * 10).roundToDouble() / 10;
