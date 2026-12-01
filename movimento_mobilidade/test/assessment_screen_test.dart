import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movimento_mobilidade/src/flow.dart';
import 'package:movimento_mobilidade/src/services/assessment_history_store.dart';
import 'package:movimento_mobilidade/src/views/assessment_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A câmera nunca termina de abrir: a tela fica na captura.
class _PendingCamera extends CameraPlatform {
  @override
  Future<List<CameraDescription>> availableCameras() =>
      Completer<List<CameraDescription>>().future;
}

void main() {
  testWidgets('"Senti dor" encerra na hora e não salva', (tester) async {
    SharedPreferences.setMockInitialValues({});
    CameraPlatform.instance = _PendingCamera();
    final voz = <String>[];
    const canal = MethodChannel('flutter_tts');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal,
        (call) async {
      voz.add(call.method == 'speak' ? '${call.arguments}' : call.method);
      return 1;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(canal, null));
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final fluxo = AvaliacaoFluxo();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
              flowRoute((_) => AssessmentScreen(testNumber: 1, fluxo: fluxo))),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tentativa 1 de 5'), findsNothing); // sem preview

    await tester.tap(find.text('Senti dor'));
    await tester.pump();
    expect(
        find.text('Teste encerrado. Procure orientação de um profissional.'),
        findsOneWidget);

    await tester.tap(find.text('Voltar'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('abrir'), findsOneWidget);
    expect(fluxo.resultado, isNull);
    expect(await AssessmentHistoryStore().loadAll(), isEmpty);
    // Fechar a tela não corta a fala de encerramento.
    expect(voz.last,
        'Teste encerrado. Procure orientação de um profissional.');
  });
}
