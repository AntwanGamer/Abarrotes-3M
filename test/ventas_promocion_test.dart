import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/controllers/ventas_controller.dart';
import 'package:abarrotes3m/models/promocion.dart';

Promocion _promocion({
  required String tipo,
  required double cantidadMinima,
  double? cantidadPaga,
  required double valorDescuento,
  int id = 1,
}) {
  final ahora = DateTime(2025, 1, 1);
  return Promocion(
    idPromocion: id,
    nombrePromocion: 'Promoción de prueba',
    idProducto: 1,
    tipoPromocion: tipo,
    cantidadMinima: cantidadMinima,
    cantidadPaga: cantidadPaga,
    valorDescuento: valorDescuento,
    fechaInicio: ahora,
    fechaFin: ahora.add(const Duration(days: 1)),
    fechaRegistro: ahora,
    fechaActualizacion: ahora,
    uuidSync: 'test',
  );
}

void main() {
  group('descuentos de promociones en ItemVenta', () {
    test('aplica porcentaje al subtotal y actualiza el importe', () {
      final item = ItemVenta(
        codigo: 'P1',
        descripcion: 'Producto',
        precioVenta: 20,
        cantidad: 2,
        promociones: [
          _promocion(tipo: 'Porcentaje', cantidadMinima: 2, valorDescuento: 10),
        ],
      );

      expect(item.descuentoPromocional, 4);
      expect(item.importe, 36);
    });

    test('aplica el monto fijo al cumplir la cantidad mínima', () {
      final item = ItemVenta(
        codigo: 'P1',
        descripcion: 'Producto',
        precioVenta: 10,
        cantidad: 3,
        promociones: [
          _promocion(tipo: 'Monto', cantidadMinima: 2, valorDescuento: 2),
        ],
      );

      expect(item.descuentoPromocional, 2);
      expect(item.importe, 28);
    });

    test('descuenta las unidades gratis en cada paquete completo', () {
      final item = ItemVenta(
        codigo: 'P1',
        descripcion: 'Producto',
        precioVenta: 10,
        cantidad: 7,
        promociones: [
          _promocion(
            tipo: 'Multiple',
            cantidadMinima: 3,
            cantidadPaga: 2,
            valorDescuento: 0,
          ),
        ],
      );

      expect(item.descuentoPromocional, 20);
      expect(item.importe, 50);
    });

    test('selecciona solo la promoción compatible de mayor ahorro', () {
      final porcentaje = _promocion(
        id: 1,
        tipo: 'Porcentaje',
        cantidadMinima: 1,
        valorDescuento: 10,
      );
      final monto = _promocion(
        id: 2,
        tipo: 'Monto',
        cantidadMinima: 1,
        valorDescuento: 3,
      );
      final item = ItemVenta(
        codigo: 'P1',
        descripcion: 'Producto',
        precioVenta: 10,
        cantidad: 1,
        promociones: [porcentaje, monto],
      );

      expect(item.promocionAplicada?.idPromocion, 2);
      expect(item.descuentoPromocional, 3);
    });

    test('no aplica descuento si no cumple la cantidad mínima', () {
      final item = ItemVenta(
        codigo: 'P1',
        descripcion: 'Producto',
        precioVenta: 10,
        cantidad: 1,
        promociones: [
          _promocion(tipo: 'Porcentaje', cantidadMinima: 2, valorDescuento: 50),
        ],
      );

      expect(item.promocionAplicada, isNull);
      expect(item.importe, 10);
    });
  });
}
