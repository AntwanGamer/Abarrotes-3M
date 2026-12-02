import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/permisos_ventanas.dart';
import 'package:abarrotes3m/models/usuario_db.dart';
import 'package:abarrotes3m/repositories/cortes_caja_repository.dart';
import 'package:abarrotes3m/screens/clientes_view.dart';
import 'package:abarrotes3m/screens/corte_view.dart';
import 'package:abarrotes3m/screens/home_screen.dart';

void main() {
  group('Corte de cajero: Dinero en Caja', () {
    test('fondo + ventas en efectivo + abonos + entradas − salidas − devoluciones', () {
      expect(
        totalDineroEnCaja(
          fondo: 500,
          ventasEfectivo: 1200, // incluye 72 de una venta que luego se canceló
          abonosEfectivo: 150,
          entradas: 100,
          salidas: 80,
          devolucionesEfectivo: 72,
        ),
        1798,
      );
    });

    test('sin movimientos el total es el fondo', () {
      expect(
        totalDineroEnCaja(
          fondo: 300,
          ventasEfectivo: 0,
          abonosEfectivo: 0,
          entradas: 0,
          salidas: 0,
          devolucionesEfectivo: 0,
        ),
        300,
      );
    });
  });

  group('Corte del día: Ganancia por Departamento', () {
    test('la suma por departamento es exactamente la ganancia total', () {
      // Valores reales del corte #1 de la base local.
      final deptos = [
        {'nombre': 'tarro a granel', 'ganancia': 92.0},
        {'nombre': 'General', 'ganancia': 92.0},
        {'nombre': 'barril frijol', 'ganancia': 36.0},
        {'nombre': 'Sabritas', 'ganancia': -9.0},
        {'nombre': 'Sodas', 'ganancia': 37.0},
        {'nombre': 'Bebidas Hielera', 'ganancia': -3.9},
      ];
      expect(sumaGananciaDepartamentos(deptos), 244.10);
    });

    test('incluye "- Sin Departamento -" y no arrastra errores de punto flotante', () {
      final deptos = [
        {'nombre': etiquetaSinDepartamento, 'ganancia': 0.1},
        {'nombre': 'Abarrotes', 'ganancia': 0.2},
      ];
      expect(sumaGananciaDepartamentos(deptos), 0.3);
      expect(etiquetaSinDepartamento, '- Sin Departamento -');
    });
  });

  group('Atajos con un diálogo abierto', () {
    testWidgets('F2 no cambia a Clientes en segundo plano mientras hay un diálogo', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      CortesCajaRepository.instance.limpiarCorte();

      final usuario = UsuarioDB(
        idUsuario: 1,
        nombreUsuario: 'admin',
        hashPassword: '',
        permisosVentanas: PermisosVentanas.todos(),
        fechaRegistro: DateTime.now(),
        fechaActualizacion: DateTime.now(),
        uuidSync: 'u1',
        nombreCompleto: '',
      );
      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: usuario)));
      await tester.pumpAndSettle();

      // Sin turno abierto, HomeScreen muestra el diálogo de apertura de turno.
      expect(find.byType(Dialog), findsWidgets);

      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(find.byType(ClientesView), findsNothing);
    });
  });
}
