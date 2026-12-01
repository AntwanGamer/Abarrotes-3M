import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/permisos_ventanas.dart';
import 'package:abarrotes3m/models/usuario_db.dart';
import 'package:abarrotes3m/screens/home_screen.dart';
import 'package:abarrotes3m/services/database_service.dart';

void main() {
  final db = DatabaseService.instance;

  tearDown(() {
    db.detenerVigilanciaLocal();
    db.localDisponibleDeNuevo.value = false;
  });

  group('H12 vigilancia de PostgreSQL local', () {
    test('sigue probando mientras la base local no responde', () async {
      var intentos = 0;
      db.iniciarVigilanciaLocal(
        intervalo: const Duration(milliseconds: 10),
        probar: () async {
          intentos++;
          return false;
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(intentos, greaterThanOrEqualTo(2));
      expect(db.vigilandoLocal, isTrue);
      expect(db.localDisponibleDeNuevo.value, isFalse);
    });

    test('al responder avisa y detiene la vigilancia sin cambiar de modo', () async {
      final modoAntes = db.isCloudOnlyMode;
      var intentos = 0;
      db.iniciarVigilanciaLocal(
        intervalo: const Duration(milliseconds: 10),
        probar: () async => ++intentos >= 2,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(db.localDisponibleDeNuevo.value, isTrue);
      expect(db.vigilandoLocal, isFalse);
      expect(intentos, 2);
      expect(db.isCloudOnlyMode, modoAntes);
    });

    test('un error en la prueba no detiene la vigilancia', () async {
      db.iniciarVigilanciaLocal(
        intervalo: const Duration(milliseconds: 10),
        probar: () async => throw StateError('sin conexión'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(db.vigilandoLocal, isTrue);
      expect(db.localDisponibleDeNuevo.value, isFalse);
    });
  });

  group('H12 indicador en HomeScreen', () {
    testWidgets('muestra Modo Solo Nube y luego el aviso de reinicio', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      expect(db.isCloudOnlyMode, isTrue, reason: 'sin init() el servicio arranca en Modo Solo Nube');

      final usuario = UsuarioDB(
        idUsuario: 1,
        nombreUsuario: 'admin',
        hashPassword: '',
        permisosVentanas: PermisosVentanas.todos(),
        fechaRegistro: DateTime.now(),
        fechaActualizacion: DateTime.now(),
        uuidSync: 'uuid-1',
        nombreCompleto: '',
      );
      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: usuario)));
      await tester.pumpAndSettle();
      expect(find.text('Trabajando sólo en la nube'), findsOneWidget);

      db.localDisponibleDeNuevo.value = true;
      await tester.pump();
      expect(find.text('Base local disponible: reinicie el programa'), findsOneWidget);
      expect(find.text(HomeScreen.avisoReinicioLocal), findsOneWidget);
    });
  });
}
