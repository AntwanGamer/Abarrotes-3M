import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/controllers/ventas_controller.dart';
import 'package:abarrotes3m/models/producto.dart';
import 'package:abarrotes3m/models/promocion.dart';
import 'package:abarrotes3m/screens/ventas_view.dart';

Producto _productoPrueba({
  int id = 10,
  String codigo = '7501013105858',
  String descripcion = 'Jugo',
  double precioVenta = 20.0,
  double? precioMayoreo = 14.0,
  double? cantidadMayoreo = 3.0,
  double existencia = 0.0,
  bool usaInventario = false,
  String tipoVenta = 'Unidad',
}) {
  final ahora = DateTime(2026, 1, 1);
  return Producto(
    idProducto: id,
    codigoBarras: codigo,
    descripcion: descripcion,
    idDepartamento: 1,
    tipoVenta: tipoVenta,
    precioCosto: 16.5,
    precioVenta: precioVenta,
    precioMayoreo: precioMayoreo,
    cantidadMayoreo: cantidadMayoreo,
    usaInventario: usaInventario,
    existencia: existencia,
    inventarioMinimo: 0.0,
    inventarioMaximo: 0.0,
    aplicaIva: false,
    tasaIva: 0.0,
    estatus: 'Activo',
    fechaRegistro: ahora,
    fechaActualizacion: ahora,
    uuidSync: 'test-uuid',
  );
}

Promocion _promocionPrueba({
  int id = 1,
  int idProducto = 10,
  String tipo = 'Porcentaje',
  double cantidadMinima = 2.0,
  double? cantidadPaga,
  double valorDescuento = 10.0,
}) {
  final ahora = DateTime(2026, 1, 1);
  return Promocion(
    idPromocion: id,
    nombrePromocion: 'Promo prueba',
    idProducto: idProducto,
    tipoPromocion: tipo,
    cantidadMinima: cantidadMinima,
    cantidadPaga: cantidadPaga,
    valorDescuento: valorDescuento,
    fechaInicio: ahora,
    fechaFin: ahora.add(const Duration(days: 30)),
    fechaRegistro: ahora,
    fechaActualizacion: ahora,
    uuidSync: 'promo-uuid',
  );
}

void main() {
  group('VentasController - cantidad y actualización de tickets', () {
    test('actualizarCantidad modifica la cantidad y recalcula mayoreo e importe', () {
      final ctrl = VentasController();
      ctrl.agregarItem(
        ItemVenta(
          idProducto: 10,
          codigo: '7501013105858',
          descripcion: 'Jugo',
          precioVenta: 20.0,
          precioMayoreo: 14.0,
          cantidadMayoreo: 3.0,
          cantidad: 1.0,
          existencia: 0.0,
          usaInventario: false,
        ),
      );

      expect(ctrl.ticketActivo.total, 20.0);

      ctrl.actualizarCantidad(0, 3.0);

      expect(ctrl.ticketActivo.items.first.cantidad, 3.0);
      expect(ctrl.ticketActivo.items.first.precioEfectivo, 14.0);
      expect(ctrl.ticketActivo.total, 42.0);
    });

    test('refrescarTickets actualiza parámetros y promociones en todos los tickets abiertos', () async {
      final ctrl = VentasController();
      ctrl.agregarItem(
        ItemVenta(
          idProducto: 10,
          codigo: '7501013105858',
          descripcion: 'Jugo',
          precioVenta: 20.0,
          precioMayoreo: 14.0,
          cantidadMayoreo: 3.0,
          cantidad: 2.0,
          existencia: 0.0,
          usaInventario: false,
          forzarMayoreo: true,
        ),
      );

      ctrl.crearTicket('Ticket 2');
      ctrl.agregarItem(
        ItemVenta(
          idProducto: 10,
          codigo: '7501013105858',
          descripcion: 'Jugo',
          precioVenta: 20.0,
          cantidad: 2.0,
          existencia: 0.0,
          usaInventario: false,
        ),
      );
      ctrl.agregarItem(
        ItemVenta(
          idProducto: 99,
          codigo: 'ART-COMUN',
          descripcion: 'Artículo personalizado',
          precioVenta: 15.0,
          cantidad: 1.0,
          existencia: 0.0,
          usaInventario: false,
        ),
      );

      final productoActualizado = _productoPrueba(
        id: 10,
        codigo: '7501013105858',
        descripcion: 'Jugo 1L Actualizado',
        precioVenta: 25.0,
        precioMayoreo: null,
        cantidadMayoreo: null,
        existencia: 12.0,
        usaInventario: true,
      );
      final promoNueva = _promocionPrueba(
        id: 5,
        idProducto: 10,
        tipo: 'Porcentaje',
        cantidadMinima: 2.0,
        valorDescuento: 20.0,
      );

      await ctrl.refrescarTickets(
        cargarProductos: (ids) async {
          expect(ids, [10]); // ART-COMUN (99) no debe consultarse
          return [productoActualizado];
        },
        cargarPromociones: (ids) async {
          expect(ids, [10]);
          return {
            10: [promoNueva],
          };
        },
      );

      // Ticket 1 actualizado
      final itemT1 = ctrl.tickets[0].items.first;
      expect(itemT1.descripcion, 'Jugo 1L Actualizado');
      expect(itemT1.precioVenta, 25.0);
      expect(itemT1.precioMayoreo, isNull);
      expect(itemT1.forzarMayoreo, isFalse);
      expect(itemT1.usaInventario, isTrue);
      expect(itemT1.existencia, 12.0);
      expect(itemT1.promociones.length, 1);
      // 2 * 25 = 50, con 20% desc = 40
      expect(itemT1.importe, 40.0);

      // Ticket 2 actualizado y ART-COMUN intacto
      final itemT2 = ctrl.tickets[1].items[0];
      expect(itemT2.descripcion, 'Jugo 1L Actualizado');
      expect(itemT2.importe, 40.0);

      final artComun = ctrl.tickets[1].items[1];
      expect(artComun.descripcion, 'Artículo personalizado');
      expect(artComun.precioVenta, 15.0);
    });
  });

  group('VentasView - existencias N/A y edición de cantidad por clic', () {
    setUp(() {
      final ctrl = VentasController.instance;
      while (ctrl.tickets.length > 1) {
        ctrl.cerrarTicket(ctrl.tickets.length - 1);
      }
      ctrl.limpiarTicketActual();
    });

    tearDown(() {
      final ctrl = VentasController.instance;
      while (ctrl.tickets.length > 1) {
        ctrl.cerrarTicket(ctrl.tickets.length - 1);
      }
      ctrl.limpiarTicketActual();
    });

    testWidgets('muestra N/A si usaInventario es false y permite cambiar cantidad al clickear Cant.', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VentasController.instance.agregarItem(
        ItemVenta(
          codigo: '7501013105858',
          descripcion: 'Jugo',
          precioVenta: 20.0,
          cantidad: 1.0,
          existencia: 0.0,
          usaInventario: false,
        ),
      );
      VentasController.instance.agregarItem(
        ItemVenta(
          codigo: '123',
          descripcion: 'Coca 600ml',
          precioVenta: 24.0,
          cantidad: 2.0,
          existencia: 19.0,
          usaInventario: true,
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: VentasView()),
        ),
      );
      await tester.pumpAndSettle();

      // Producto sin inventario muestra N/A en lugar de 0
      expect(find.text('N/A'), findsOneWidget);
      // Producto con inventario muestra su existencia numérica
      expect(find.text('19'), findsOneWidget);

      // Click en la columna cantidad de Jugo (actualmente '1')
      await tester.tap(find.text('1').first);
      await tester.pumpAndSettle();

      expect(find.text('Cambiar Cantidad'), findsOneWidget);

      final campoCantidad = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(campoCantidad, '4');
      await tester.tap(find.text('Aceptar [ENTER]'));
      await tester.pumpAndSettle();

      expect(VentasController.instance.ticketActivo.items.first.cantidad, 4.0);
      expect(find.text('4'), findsOneWidget);
    });
  });
}
