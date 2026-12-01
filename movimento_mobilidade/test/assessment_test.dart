import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:movimento_mobilidade/src/models/assessment_models.dart';
import 'package:movimento_mobilidade/src/models/joint_angle.dart';
import 'package:movimento_mobilidade/src/services/assessment_csv.dart';
import 'package:movimento_mobilidade/src/services/framing_checker.dart';
import 'package:movimento_mobilidade/src/services/rep_tracker.dart';

const screen = Size(400, 800);

Map<String, Point2D> body({
  double cx = 200,
  double top = 100,
  double bottom = 700,
  double shoulderHalf = 50,
}) {
  final h = bottom - top;
  return {
    'NOSE': Point2D(cx, top),
    'LEFT_SHOULDER': Point2D(cx - shoulderHalf, top + h * 0.13),
    'RIGHT_SHOULDER': Point2D(cx + shoulderHalf, top + h * 0.13),
    'LEFT_HIP': Point2D(cx - 30, top + h * 0.50),
    'RIGHT_HIP': Point2D(cx + 30, top + h * 0.50),
    'LEFT_KNEE': Point2D(cx - 30, top + h * 0.75),
    'RIGHT_KNEE': Point2D(cx + 30, top + h * 0.75),
    'LEFT_ANKLE': Point2D(cx - 30, bottom),
    'RIGHT_ANKLE': Point2D(cx + 30, bottom),
  };
}

ExtractedPoseData pose(Map<String, Point2D> lm, {double yaw = 0}) =>
    ExtractedPoseData(angles: const {}, landmarks: lm, bodyOrientationAngle: yaw);

void main() {
  group('FramingChecker lado em perfil', () {
    ExtractedPoseData sided(String side) => ExtractedPoseData(
        angles: const {},
        landmarks: {
          for (final e in body().entries)
            if (!e.key.startsWith(side == 'LEFT' ? 'RIGHT_' : 'LEFT_')) e.key: e.value
        },
        bodyOrientationAngle: 80,
        visibleSide: side);

    test('lado errado em perfil pede para virar o outro lado', () {
      final s = FramingChecker.evaluate(
          sided('RIGHT'), screen, CaptureView.profileLeft);
      expect(s.issue, FramingIssue.wrongOrientation);
      expect(s.message, contains('esquerdo'));
    });

    test('lado correto em perfil é aceito', () {
      final s = FramingChecker.evaluate(
          sided('LEFT'), screen, CaptureView.profileLeft);
      expect(s.issue, isNot(FramingIssue.wrongOrientation));
    });
  });

  group('FramingChecker', () {
    test('aceita corpo inteiro, centralizado, de frente', () {
      final s = FramingChecker.evaluate(pose(body()), screen, CaptureView.frontal);
      expect(s.isInside, isTrue);
    });

    test('sem pessoa', () {
      final s = FramingChecker.evaluate(null, screen, CaptureView.frontal);
      expect(s.issue, FramingIssue.noPerson);
    });

    test('pés cortados pela borda inferior', () {
      final s = FramingChecker.evaluate(
          pose(body(bottom: 790)), screen, CaptureView.frontal);
      expect(s.issue, FramingIssue.bodyCutOff);
    });

    test('muito longe e muito perto', () {
      expect(
          FramingChecker.evaluate(
                  pose(body(top: 350, bottom: 550)), screen, CaptureView.frontal)
              .issue,
          FramingIssue.tooFar);
      expect(
          FramingChecker.evaluate(
                  pose(body(top: 40, bottom: 760)), screen, CaptureView.frontal)
              .issue,
          FramingIssue.tooClose);
    });

    test('descentralizado', () {
      final s = FramingChecker.evaluate(
          pose(body(cx: 300)), screen, CaptureView.frontal);
      expect(s.issue, FramingIssue.offCenter);
    });

    test('orientação: frontal exige yaw baixo, perfil exige yaw alto', () {
      expect(
          FramingChecker.evaluate(pose(body(), yaw: 70), screen, CaptureView.frontal)
              .issue,
          FramingIssue.wrongOrientation);
      expect(
          FramingChecker.evaluate(
                  pose(body(), yaw: 10), screen, CaptureView.profileLeft)
              .issue,
          FramingIssue.wrongOrientation);
      expect(
          FramingChecker.evaluate(
                  pose(body(), yaw: 80), screen, CaptureView.profileRight)
              .isInside,
          isTrue);
    });
  });

  group('RepTracker', () {
    /// Alimenta o contador com um quadro a cada 0,1 s.
    late double time;
    setUp(() => time = 0);

    void feed(RepTracker t, double angle, double seconds) {
      for (var i = 0; i < (seconds * 10).round(); i++) {
        t.update(
            t.isAbduction
                ? {'ombro_esq': angle, 'ombro_dir': angle}
                : {'joelho_dir': angle, 'quadril_dir': angle - 20},
            time);
        time += 0.1;
      }
    }

    test('abdução: conta 3 repetições sustentadas', () {
      final t = RepTracker(kProtocolMovements[0]);
      for (var rep = 0; rep < 3; rep++) {
        feed(t, 20, 1);
        feed(t, 95.0 + rep, 3);
        feed(t, 20, 1);
      }
      expect(t.isComplete, isTrue);
      expect(t.brokenAttempts, 0);
      expect([for (final r in t.reps) r.angles['ombro_esq']], [95, 96, 97]);
      expect(t.toResult().averages['ombro_esq'], 96.0);
    });

    test('registra o valor sustentado, não o instante de pico', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      feed(t, 92, 0.1); // passou do ponto por um instante
      feed(t, 100, 3);
      expect(t.reps.single.angles['joelho_dir'], 100);
      expect(t.reps.single.minAngles['joelho_dir'], 92);
    });

    test('só conta depois de 2 s parado, com contagem 3, 2, 1', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      expect(t.countdown, isNull);
      final seen = <int>[];
      var done = false;
      for (var i = 0; i < 40 && !done; i++) {
        done = t.update({'joelho_dir': 100}, time);
        time += 0.1;
        final c = t.countdown;
        if (c != null && (seen.isEmpty || seen.last != c)) seen.add(c);
        if (i < 20) expect(done, isFalse);
      }
      expect(done, isTrue);
      expect(seen, [3, 2, 1]);
    });

    test('sair antes do fim não conta e exige voltar ao início', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      feed(t, 100, 1.5);
      expect(t.phase, RepPhase.holding);
      feed(t, 125, 0.5);
      expect(t.brokenAttempts, 1);
      expect(t.phase, RepPhase.returning);
      feed(t, 100, 3); // desceu de novo sem voltar ao início
      expect(t.reps, isEmpty);
      feed(t, 170, 0.5);
      feed(t, 100, 3);
      expect(t.reps.length, 1);
      expect(t.brokenAttempts, 1);
    });

    test('voltar sem segurar não conta', () {
      final t = RepTracker(kProtocolMovements[1]);
      for (final k in [170.0, 140.0, 105.0, 100.0, 140.0, 165.0]) {
        feed(t, k, 0.1);
      }
      expect(t.reps, isEmpty);
      expect(t.brokenAttempts, 1);
      expect(t.phase, RepPhase.rest);
    });

    test('um quadro fora da tolerância não interrompe', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      feed(t, 100, 1.5);
      feed(t, 130, 0.1);
      feed(t, 100, 1.5);
      expect(t.reps.single.angles['joelho_dir'], 100);
      expect(t.brokenAttempts, 0);
    });

    test('ir mais fundo reinicia a contagem sem invalidar', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      feed(t, 115, 1.5);
      feed(t, 95, 1.5);
      expect(t.reps, isEmpty);
      feed(t, 95, 1.5);
      expect(t.reps.single.angles['joelho_dir'], 95);
      expect(t.brokenAttempts, 0);
    });

    test('sem leitura por muito tempo, a sustentação é perdida', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 1);
      feed(t, 100, 1);
      time += 1.5;
      feed(t, 100, 0.1);
      expect(t.reps, isEmpty);
      expect(t.brokenAttempts, 1);
    });

    test('agachamento de perfil ignora o lado oposto', () {
      final t = RepTracker(kProtocolMovements[1]);
      for (var i = 0; i < 35; i++) {
        t.update({
          'joelho_dir': i < 5 ? 170.0 : 100.0,
          'joelho_esq': 170,
        }, time);
        time += 0.1;
      }
      expect(t.reps.single.angles.containsKey('joelho_esq'), isFalse);
    });

    /// Uma tentativa em que a pessoa volta sem segurar.
    void miss(RepTracker t) {
      feed(t, 170, 0.5);
      feed(t, 100, 0.1);
      feed(t, 170, 0.5);
    }

    /// Uma repetição sustentada.
    void good(RepTracker t) {
      feed(t, 170, 0.5);
      feed(t, 100, 3);
      feed(t, 170, 0.5);
    }

    test('termina com 3 válidas, sem usar todas as tentativas', () {
      final t = RepTracker(kProtocolMovements[1]);
      good(t);
      miss(t);
      good(t);
      expect(t.isComplete, isFalse);
      good(t);
      expect([t.isComplete, t.isValid, t.attempts], [true, true, 4]);
    });

    test('com 2 válidas em 5 tentativas, o teste é válido', () {
      final t = RepTracker(kProtocolMovements[1]);
      good(t);
      miss(t);
      miss(t);
      good(t);
      expect(t.isComplete, isFalse);
      miss(t);
      expect([t.isComplete, t.isValid, t.reps.length], [true, true, 2]);
    });

    test('com 1 válida em 5 tentativas, o teste não é válido', () {
      final t = RepTracker(kProtocolMovements[1]);
      good(t);
      for (var i = 0; i < 4; i++) {
        miss(t);
      }
      expect([t.isComplete, t.isValid, t.attempts], [true, false, 5]);
      good(t); // não há sexta tentativa
      expect([t.attempts, t.reps.length], [5, 1]);
    });

    test('sair do enquadramento gasta a tentativa em andamento', () {
      final t = RepTracker(kProtocolMovements[1]);
      feed(t, 170, 0.5);
      t.cancelActive(); // parado: nada a descartar
      expect(t.attempts, 0);
      feed(t, 100, 1);
      t.cancelActive();
      expect(t.attempts, 1);
    });

    test('cancelamento zera a tentativa', () {
      final t = RepTracker(kProtocolMovements[0]);
      feed(t, 90, 1);
      t.cancelActive();
      expect(t.phase, RepPhase.rest);
      expect(t.countdown, isNull);
      expect(t.reps, isEmpty);
    });
  });

  group('ROM, descartes e privacidade', () {
    RepTracker threeReps() {
      final t = RepTracker(kProtocolMovements[0]);
      var time = 0.0;
      void feed(double a) {
        t.update({'ombro_esq': a, 'ombro_dir': a}, time,
            confidences: {'ombro_esq': 0.9, 'ombro_dir': 0.8});
        time += 0.4;
      }

      for (final peak in [95.0, 96.0, 97.0]) {
        for (final a in [20.0, ...List.filled(8, peak), 25.0]) {
          feed(a);
        }
      }
      return t;
    }

    test('3 repetições geram 3 registros com mín. e máx. (RF07)', () {
      final reps = threeReps().reps;
      expect(reps.length, 3);
      expect([for (final r in reps) r.minAngles['ombro_dir']], [20, 20, 20]);
      expect([for (final r in reps) r.maxAngles['ombro_dir']], [95, 96, 97]);
    });

    test('conta quadros descartados (RF06)', () {
      final t = RepTracker(kProtocolMovements[0]);
      t.update({'ombro_esq': 20, 'ombro_dir': 20}, 0);
      t.update({'ombro_esq': 20}, 0.1);
      t.discardFrame();
      expect(t.toResult().processedFrames, 3);
      expect(t.toResult().discardedFrames, 2);
    });

    test('CSV traz o esquema completo e sobrevive ao JSON (RF09)', () {
      final record = AssessmentRecord(
          id: '1',
          createdAt: DateTime(2026, 11, 25),
          testNumber: 1,
          movements: [threeReps().toResult()]);
      final back = AssessmentRecord.fromJson(record.toJson());
      final lines = AssessmentCsv.build(back).split('\n');
      expect(lines.first, AssessmentCsv.header.join(','));
      expect(lines,
          contains('2026-11-25T00:00:00.000,1,Abdução de ombro,1,direito,ombro,95.0,0.80,20.0,95.0,28,0'));
      for (final l in lines) {
        expect(l.split(',').length, AssessmentCsv.header.length);
      }
    });

    test('código de voluntário de registro antigo é ignorado', () {
      final old = AssessmentRecord.fromJson({
        'id': '1',
        'createdAt': '2026-11-23T10:00:00.000',
        'volunteerCode': 'V07',
        'testNumber': 1,
        'movements': [
          {'movementId': 'abducao_ombro', 'reps': [
            {'index': 1, 'angles': {'ombro_dir': 90}}
          ]}
        ],
      });
      expect(old.testNumber, 1);
      expect(old.toJson(), isNot(contains('volunteerCode')));
      expect(AssessmentCsv.build(old), isNot(contains('V07')));
    });
  });

  group('Resultado e histórico', () {
    final record = AssessmentRecord(
      id: '1',
      createdAt: DateTime(2026, 11, 18, 9, 30),
      testNumber: 2,
      movements: const [
        MovementResult(movementId: 'abducao_ombro', reps: [
          RepMeasurement(index: 1, angles: {'ombro_esq': 90, 'ombro_dir': 88}),
          RepMeasurement(index: 2, angles: {'ombro_esq': 94, 'ombro_dir': 92}),
          RepMeasurement(index: 3, angles: {'ombro_esq': 92, 'ombro_dir': 90}),
        ]),
      ],
    );

    test('média e desvio padrão por articulação', () {
      final m = record.movements.first;
      expect(m.averages['ombro_esq'], 92.0);
      expect(m.deviations['ombro_esq'], 2.0);
    });

    test('JSON ida e volta', () {
      final back = AssessmentRecord.fromJson(record.toJson());
      expect(back.testNumber, 2);
      expect(back.movements.first.averages['ombro_dir'], 90.0);
    });

    test('CSV inclui a média', () {
      final csv = AssessmentCsv.build(record);
      expect(csv.split('\n').first, AssessmentCsv.header.join(','));
      expect(csv, contains('media'));
    });
  });
}
