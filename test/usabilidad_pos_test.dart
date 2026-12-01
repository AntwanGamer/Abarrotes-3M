import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/producto.dart';
import 'package:abarrotes3m/services/ventana_service.dart';
import 'package:abarrotes3m/utils/precios.dart';
import 'package:abarrotes3m/widgets/dialogo_peso_granel.dart';

Producto _producto({String tipoVenta = 'Granel', double precio = 120.0}) => Producto(
      idProducto: 7,
      codigoBarras: '2000001',
      descripcion: 'Queso Chihuahua',
      idDepartamento: 1,
      tipoVenta: tipoVenta,
      precioCosto: 100,
      precioVenta: precio,
      existencia: 12.5,
      fechaRegistro: DateTime(2026),
      fechaActualizacion: DateTime(2026),
      uuidSync: 'p7',
    );

/// Abre el diálogo desde un botón y guarda lo que devuelve.
Future<List<double?>> _abrir(
  WidgetTester tester, {
  required bool basculaHabilitada,
  required Future<double?> Function() leerPeso,
  bool esperarAnimaciones = true,
}) async {
  final resultados = <double?>[];
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            resultados.add(await showDialog<double>(
              context: context,
              barrierDismissible: false,
              builder: (_) => DialogoPesoGranel(
                producto: _producto(),
                basculaHabilitada: basculaHabilitada,
                leerPeso: leerPeso,
              ),
            ));
          },
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  if (esperarAnimaciones) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
  return resultados;
}

/// Texto actual del campo de cantidad.
String _valor(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!.text;

String _importe(WidgetTester tester) =>
    (tester.widget<Text>(find.byKey(const ValueKey('importe_granel')))).data!;

void main() {
  group('Productos F3: ganancia por defecto y cálculo de precios', () {
    test('20 % por defecto desde la primera tecla del costo', () {
      expect(gananciaPorDefectoTexto, '20.00');
      expect(precioVentaDesdeTextos('1', gananciaPorDefectoTexto), '1.20');
      expect(precioVentaDesdeTextos('10', gananciaPorDefectoTexto), '12.00');
      expect(precioVentaDesdeTextos('100', gananciaPorDefectoTexto), '120.00');
    });

    test('ganancia vacía o inválida usa 20 %', () {
      expect(precioVentaDesdeTextos('50', ''), '60.00');
      expect(precioVentaDesdeTextos('50', 'abc'), '60.00');
    });

    test('costo vacío o inválido no toca el precio de venta', () {
      expect(precioVentaDesdeTextos('', '20'), isNull);
      expect(precioVentaDesdeTextos('x', '20'), isNull);
    });

    test('acepta coma decimal y otras ganancias', () {
      expect(precioVentaDesdeTextos('12,50', '30'), '16.25');
      expect(calcularPrecioVenta(80, 0), 80);
    });

    test('precio de venta manual recalcula la ganancia', () {
      expect(gananciaDesdeTextos('100', '150'), '50.00');
      expect(gananciaDesdeTextos('100', '90'), '-10.00');
      expect(gananciaDesdeTextos('0', '90'), isNull);
      expect(gananciaDesdeTextos('100', ''), isNull);
    });
  });

  group('Ventas F1: diálogo de peso para granel', () {
    test('detecta productos a granel sin importar mayúsculas', () {
      expect(DialogoPesoGranel.esGranel(_producto(tipoVenta: 'Granel')), isTrue);
      expect(DialogoPesoGranel.esGranel(_producto(tipoVenta: 'granel')), isTrue);
      expect(DialogoPesoGranel.esGranel(_producto(tipoVenta: 'Unidad')), isFalse);
      expect(DialogoPesoGranel.interpretarCantidad('0,450'), 0.45);
    });

    testWidgets('muestra producto, precio por kg, existencia e importe en vivo; Enter agrega', (tester) async {
      final res = await _abrir(tester, basculaHabilitada: false, leerPeso: () async => null);
      expect(find.text('Queso Chihuahua'), findsOneWidget);
      expect(find.text('\$120.00 / kg'), findsOneWidget);
      expect(find.text('Existencia: 12.500 kg'), findsOneWidget);
      expect(_importe(tester), '\$0.00');

      await tester.enterText(find.byType(TextField), '0.450');
      await tester.pump();
      expect(_importe(tester), '\$54.00');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(res, [0.45]);
    });

    testWidgets('lee la báscula al abrir y precarga el peso', (tester) async {
      var lecturas = 0;
      final res = await _abrir(tester, basculaHabilitada: true, leerPeso: () async {
        lecturas++;
        return 1.0;
      });
      expect(lecturas, 1);
      expect(_valor(tester), '1.000');
      expect(_importe(tester), '\$120.00');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(res, [1.0]);
    });

    testWidgets('sin báscula avisa en discreto y permite captura manual', (tester) async {
      final res = await _abrir(tester, basculaHabilitada: true, leerPeso: () async => throw Exception('COM3'));
      expect(find.text(DialogoPesoGranel.avisoSinBascula), findsOneWidget);
      await tester.enterText(find.byType(TextField), '2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(res, [2.0]);
    });

    testWidgets('botón Leer Báscula vuelve a leer', (tester) async {
      var peso = 0.25;
      await _abrir(tester, basculaHabilitada: false, leerPeso: () async => peso);
      expect(_valor(tester), '0.000');
      await tester.tap(find.text('Leer Báscula'));
      await tester.pumpAndSettle();
      expect(_valor(tester), '0.250');
      peso = 0.5;
      await tester.tap(find.text('Leer Báscula'));
      await tester.pumpAndSettle();
      expect(_valor(tester), '0.500');
    });

    testWidgets('la lectura automática no pisa lo que ya se escribió', (tester) async {
      final lectura = Completer<double?>();
      await _abrir(
        tester,
        basculaHabilitada: true,
        leerPeso: () => lectura.future,
        esperarAnimaciones: false,
      );
      await tester.enterText(find.byType(TextField), '3');
      lectura.complete(0.75);
      await tester.pumpAndSettle();
      expect(_valor(tester), '3');
    });

    testWidgets('peso 0 no se agrega', (tester) async {
      final res = await _abrir(tester, basculaHabilitada: false, leerPeso: () async => null);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(res, isEmpty);
      expect(find.text('Captura un peso o cantidad mayor a 0.'), findsOneWidget);
    });

    testWidgets('Esc cancela sin agregar', (tester) async {
      final res = await _abrir(tester, basculaHabilitada: false, leerPeso: () async => null);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(res, [null]);
      expect(find.byType(DialogoPesoGranel), findsNothing);
    });
  });

  group('Pantalla completa', () {
    const enter = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: LogicalKeyboardKey.enter,
      timeStamp: Duration.zero,
    );
    const numpadEnter = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.numpadEnter,
      logicalKey: LogicalKeyboardKey.numpadEnter,
      timeStamp: Duration.zero,
    );
    const f11 = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.f11,
      logicalKey: LogicalKeyboardKey.f11,
      timeStamp: Duration.zero,
    );

    test('Alt + Enter alterna; Enter solo y F11 no', () {
      expect(VentanaService.esAtajoPantallaCompleta(enter, altPresionado: true), isTrue);
      expect(VentanaService.esAtajoPantallaCompleta(numpadEnter, altPresionado: true), isTrue);
      expect(VentanaService.esAtajoPantallaCompleta(enter, altPresionado: false), isFalse);
      expect(VentanaService.esAtajoPantallaCompleta(f11, altPresionado: false), isFalse);
      expect(VentanaService.esAtajoPantallaCompleta(f11, altPresionado: true), isFalse);
    });
  });
}
