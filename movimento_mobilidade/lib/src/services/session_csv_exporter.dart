import '../models/joint_angle.dart';
import '../models/protocol_models.dart';
import '../utils/csv_utils.dart';

/// Exportação de sessão em CSV (RF09).
///
/// Esquema (Plano de Ação v2 / 06_01 seção 6.4):
/// data_hora, movimento, lado, articulacao, angulo, confianca,
/// rom_min, rom_max
///
/// `confianca` fica vazia quando o motor de pose não informa o valor
/// agregado da articulação; nunca é preenchida com valor inventado.
class SessionCsvExporter {
  SessionCsvExporter._();

  static const List<String> header = [
    'data_hora',
    'movimento',
    'lado',
    'articulacao',
    'angulo',
    'confianca',
    'rom_min',
    'rom_max',
  ];

  static String _formatAngle(double? value) =>
      value == null ? '' : value.toStringAsFixed(1);

  static String build({
    required DateTime when,
    required JointAngleTracker tracker,
    required List<PostureEvaluationResult> postures,
  }) {
    final stamp = when.toIso8601String();
    final rows = <String>[header.join(',')];

    for (final posture in postures) {
      posture.capturedAngles.forEach((key, angle) {
        final rec = tracker.records[key];
        rows.add([
          stamp,
          escapeCsvCell(posture.postureTitle),
          jointSideLabel(key),
          jointBaseKey(key),
          _formatAngle(angle),
          '',
          _formatAngle(rec?.minAngle),
          _formatAngle(rec?.maxAngle),
        ].join(','));
      });
    }
    return '${rows.join('\n')}\n';
  }
}
