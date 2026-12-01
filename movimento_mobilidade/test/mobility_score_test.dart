import 'package:flutter_test/flutter_test.dart';
import 'package:movimento_mobilidade/src/models/assessment_models.dart';
import 'package:movimento_mobilidade/src/models/mobility_score.dart';
import 'package:movimento_mobilidade/src/services/rep_tracker.dart';

/// As notas e faixas seguem os exemplos da coletânea de regras; o score usa as
/// 4 articulações avaliadas.
void main() {
  const example = {
    MobilityJoint.ombroDir: 172.0,
    MobilityJoint.ombroEsq: 165.0,
    MobilityJoint.quadril: 110.0,
    MobilityJoint.joelho: 128.0,
  };

  test('nota e faixa da abdução com R = 150°', () {
    const cases = {160: 10.0, 140: 8.7, 120: 5.3, 100: 2.7, 75: 0.0, 60: 0.0};
    cases.forEach((angle, grade) {
      expect(mobilityGrade(angle.toDouble(), 150), closeTo(grade, 0.05),
          reason: '$angle°');
    });
    expect(mobilityBand(140, 150), MobilityBand.adequada);
    expect(mobilityBand(120, 150), MobilityBand.reduzida);
    expect(mobilityBand(100, 150), MobilityBand.limitada);
  });

  test('cortes exatos das faixas', () {
    expect(mobilityBand(126, 140), MobilityBand.adequada);
    expect(mobilityBand(105, 140), MobilityBand.reduzida);
    expect(mobilityGrade(126, 140), closeTo(8, 1e-6));
    expect(mobilityGrade(105, 140), closeTo(4, 1e-6));
    expect(mobilityGrade(70, 140), 0);
  });

  test('score é a média simples das 4 notas', () {
    final s = MobilityScore.fromAngles(example, reference: MobilityReference.illustrative);
    expect(s.score, closeTo(9.15, 0.05));
    expect(s.score!.round(), 9);
  });

  test('sem as 4 articulações não há score', () {
    final s = MobilityScore.fromAngles(
        {...example}..remove(MobilityJoint.joelho));
    expect(s.score, isNull);
    expect(s.missing, [MobilityJoint.joelho]);
  });

  test('assimetria exige 15% e 10°', () {
    bool alert(double l, double r) =>
        ShoulderAsymmetry(right: r, left: l).alert;
    expect(alert(165, 172), isFalse);
    expect(alert(140, 155), isFalse);
    expect(alert(130, 165), isTrue);
    expect(
        const ShoulderAsymmetry(right: 165, left: 130).percent.round(), 21);
  });

  test('converte o registro em amplitude', () {
    final record = AssessmentRecord(
        id: '1',
        createdAt: DateTime(2026, 11, 25),
        testNumber: 1,
        reference: const MobilityReference(
            ombroDir: 160,
            ombroEsq: 160,
            quadril: 100,
            joelho: 125),
        movements: const [
          MovementResult(movementId: 'abducao_ombro', reps: [
            RepMeasurement(
                index: 1, angles: {'ombro_dir': 170, 'ombro_esq': 160}),
          ]),
          MovementResult(movementId: 'agachamento_perfil_dir', reps: [
            RepMeasurement(index: 1, angles: {
              'quadril_dir': 70,
              'joelho_dir': 52,
            }),
          ]),
        ]);
    final back = AssessmentRecord.fromJson(record.toJson());
    expect(mobilityAngles(back), {
      MobilityJoint.ombroDir: 170,
      MobilityJoint.ombroEsq: 160,
      MobilityJoint.quadril: 110,
      MobilityJoint.joelho: 128,
    });
    expect(back.reference.ombroDir, 160);
    expect(MobilityScore.fromRecord(back).score, 10);
  });

  test('dados de tornozelo de registros antigos são ignorados', () {
    final old = AssessmentRecord.fromJson({
      'id': '1',
      'createdAt': '2026-11-23T10:00:00.000',
      'testNumber': 1,
      'reference': {
        'ombroDir': 150, 'ombroEsq': 150, 'quadril': 120, 'joelho': 140,
        'tornozelo': 35,
      },
      'movements': [
        {
          'movementId': 'abducao_ombro',
          'reps': [
            {'index': 1, 'angles': {'ombro_dir': 150, 'ombro_esq': 150}}
          ]
        },
        {
          'movementId': 'agachamento_perfil_dir',
          'reps': [
            {
              'index': 1,
              'angles': {
                'quadril_dir': 60, 'joelho_dir': 40, 'tornozelo_dir': 90
              },
              'restAngles': {'tornozelo_dir': 100}
            }
          ]
        }
      ],
    });
    expect(mobilityAngles(old).keys, MobilityJoint.values);
    expect(old.analysis.score, 10);
    expect(old.reference.toJson().containsKey('tornozelo'), isFalse);
  });

  test('referência padrão', () {
    const r = MobilityReference.standard;
    expect(r.provisional, isFalse);
    expect([r.ombroDir, r.ombroEsq, r.quadril, r.joelho],
        [150.6, 148.7, 124.6, 125.2]);
  });

  test('mobilityJointReps extrai cada repetição convertida em amplitude', () {
    final record = AssessmentRecord(
      id: 'reps-1',
      createdAt: DateTime(2026, 11, 25),
      testNumber: 1,
      movements: const [
        MovementResult(movementId: 'abducao_ombro', reps: [
          RepMeasurement(index: 1, angles: {'ombro_dir': 148.2}),
          RepMeasurement(index: 2, angles: {'ombro_dir': 152.6}),
        ]),
        MovementResult(movementId: 'agachamento_perfil_dir', reps: [
          RepMeasurement(
            index: 1,
            angles: {'joelho_dir': 60.0},
          ),
          RepMeasurement(
            index: 2,
            angles: {'joelho_dir': 55.0},
          ),
        ]),
      ],
    );
    expect(mobilityJointReps(record, MobilityJoint.ombroDir), [
      (index: 1, angle: 148.2),
      (index: 2, angle: 152.6),
    ]);
    expect(mobilityJointReps(record, MobilityJoint.joelho), [
      (index: 1, angle: 120.0),
      (index: 2, angle: 125.0),
    ]);
  });

  test('cada ombro é avaliado contra a sua referência', () {
    final s = MobilityScore.fromAngles({
      MobilityJoint.ombroDir: 140,
      MobilityJoint.ombroEsq: 140,
    }, reference: MobilityReference.fromJson({
      'ombroDir': 157.0, 'ombroEsq': 156.1, 'quadril': 124.6,
      'joelho': 125.2,
    }));
    expect(s.joint(MobilityJoint.ombroDir)!.reference, 157.0);
    expect(s.joint(MobilityJoint.ombroEsq)!.reference, 156.1);
    expect(s.joint(MobilityJoint.ombroDir)!.band, MobilityBand.reduzida);
    expect(s.joint(MobilityJoint.ombroDir)!.grade, closeTo(7.8, 0.05));
  });

  test('lê referência salva com um único valor de ombro', () {
    final old = MobilityReference.fromJson(
        {'ombro': 150, 'quadril': 120, 'joelho': 140});
    expect([old.ombroDir, old.ombroEsq], [150, 150]);
    final back = MobilityReference.fromJson(
        MobilityReference.standard.toJson());
    expect([back.ombroDir, back.ombroEsq], [150.6, 148.7]);
    expect(back.note, contains('padrão'));
  });

  test('RepTracker guarda a posição em pé como linha de base', () {
    final t = RepTracker(kProtocolMovements[1]);
    var time = 0.0;
    final frames = [
      [170.0, 120.0],
      [172.0, 121.0],
      [171.0, 119.0],
      [120.0, 100.0],
      for (var i = 0; i < 10; i++) [80.0, 90.0],
      [140.0, 110.0],
      [168.0, 120.0],
    ];
    for (final f in frames) {
      t.update({'joelho_dir': f[0], 'tornozelo_dir': f[1]}, time);
      time += 0.4;
    }
    expect(t.reps.single.restAngles['joelho_dir'], 171);
    expect(t.reps.single.angles.containsKey('tornozelo_dir'), isFalse);
  });
}
