import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:abarrotes3m/main.dart';
import 'package:abarrotes3m/services/backup_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Respaldo automático al cerrar la aplicación', () {
    testWidgets(
      'muestra el mensaje de respaldo y espera a que termine el respaldo y la duración mínima antes de cerrar',
      (tester) async {
        final backupCompleter = Completer<bool>();
        int backupCalls = 0;

        await tester.pumpWidget(
          MainApp(
            home: const Scaffold(body: Center(child: Text('Pantalla Principal'))),
            isAutoBackupActivoOverride: () async => true,
            ejecutarRespaldoOverride: () {
              backupCalls++;
              return backupCompleter.future;
            },
            duracionMinimaMensaje: const Duration(seconds: 2),
          ),
        );
        await tester.pump();

        expect(
          find.text('Se está realizando un respaldo. No forzar ni apagar el equipo.'),
          findsNothing,
        );

        // Simular solicitud de cierre de la aplicación
        AppExitResponse? resultadoSalida;
        final exitFuture = WidgetsBinding.instance.handleRequestAppExit().then((res) {
          resultadoSalida = res;
          return res;
        });

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // El mensaje debe estar visible mientras el respaldo está en curso
        expect(
          find.text('Se está realizando un respaldo. No forzar ni apagar el equipo.'),
          findsOneWidget,
        );
        expect(backupCalls, 1);
        expect(resultadoSalida, isNull);

        // Si el usuario intenta cerrar de nuevo mientras respalda, se cancela sin duplicar
        final segundaSalida = await WidgetsBinding.instance.handleRequestAppExit();
        expect(segundaSalida, AppExitResponse.cancel);
        expect(backupCalls, 1);

        // Completar el respaldo antes de los 2 segundos mínimos
        backupCompleter.complete(true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(resultadoSalida, isNull);
        expect(
          find.text('Se está realizando un respaldo. No forzar ni apagar el equipo.'),
          findsOneWidget,
        );

        // Avanzar hasta cumplir la duración mínima de 2 segundos
        await tester.pump(const Duration(seconds: 2));
        final respuestaFinal = await exitFuture;
        expect(respuestaFinal, AppExitResponse.exit);
      },
    );

    testWidgets(
      'no cierra aunque pase la duración mínima si el respaldo aún no termina',
      (tester) async {
        final backupCompleter = Completer<bool>();

        await tester.pumpWidget(
          MainApp(
            home: const Scaffold(body: Center(child: Text('Pantalla Principal'))),
            isAutoBackupActivoOverride: () async => true,
            ejecutarRespaldoOverride: () => backupCompleter.future,
            duracionMinimaMensaje: const Duration(seconds: 2),
          ),
        );
        await tester.pump();

        AppExitResponse? resultadoSalida;
        final exitFuture = WidgetsBinding.instance.handleRequestAppExit().then((res) {
          resultadoSalida = res;
          return res;
        });

        await tester.pump();
        await tester.pump(const Duration(seconds: 5));

        // Aunque ya pasaron 5s, el respaldo sigue pendiente, así que NO debe cerrar aún
        expect(resultadoSalida, isNull);
        expect(
          find.text('Se está realizando un respaldo. No forzar ni apagar el equipo.'),
          findsOneWidget,
        );

        // Ahora termina el respaldo
        backupCompleter.complete(true);
        await tester.pump();
        final respuestaFinal = await exitFuture;
        expect(respuestaFinal, AppExitResponse.exit);
      },
    );

    testWidgets(
      'cierra inmediatamente sin mostrar mensaje cuando el respaldo automático está desactivado',
      (tester) async {
        int backupCalls = 0;

        await tester.pumpWidget(
          MainApp(
            home: const Scaffold(body: Center(child: Text('Pantalla Principal'))),
            isAutoBackupActivoOverride: () async => false,
            ejecutarRespaldoOverride: () async {
              backupCalls++;
              return true;
            },
            duracionMinimaMensaje: const Duration(seconds: 3),
          ),
        );
        await tester.pump();

        final exitFuture = WidgetsBinding.instance.handleRequestAppExit();
        await tester.pump();
        final respuesta = await exitFuture;

        expect(respuesta, AppExitResponse.exit);
        expect(backupCalls, 0);
        expect(
          find.text('Se está realizando un respaldo. No forzar ni apagar el equipo.'),
          findsNothing,
        );
      },
    );

    test('guardarRespaldoEnArchivo escribe JSON válido en segundo plano sin errores', () async {
      final tempDir = Directory.systemTemp.createTempSync('abarrotes3m_backup_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final ruta = '${tempDir.path}${Platform.pathSeparator}respaldo_auto_test.json';
      final payload = <String, dynamic>{
        'version': '1.0',
        'origen': 'Local',
        'tablas': <String, dynamic>{
          'tbl_productos': [
            {'nombre': 'Producto prueba', 'precio': 12.5},
          ],
        },
      };

      final archivo = await BackupService.instance.guardarRespaldoEnArchivo(payload, ruta);
      expect(archivo.existsSync(), isTrue);

      final decoded = jsonDecode(archivo.readAsStringSync()) as Map<String, dynamic>;
      expect(decoded['version'], '1.0');
      expect(decoded['origen'], 'Local');
      expect((decoded['tablas'] as Map)['tbl_productos'], hasLength(1));
    });
  });
}
