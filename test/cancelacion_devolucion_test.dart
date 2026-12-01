import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/repositories/ventas_repository.dart';

void main() {
  group('H07 calcularDevolucionInventario', () {
    test('la devolución suma la cantidad y conserva la existencia anterior', () {
      final mov = calcularDevolucionInventario(
        existenciaActual: 10,
        cantidadDevuelta: 3,
      );
      expect(mov.existenciaAnterior, 10);
      expect(mov.existenciaNueva, 13);
      expect(mov.cantidad, 3);
    });

    test('soporta cantidades a granel con decimales', () {
      final mov = calcularDevolucionInventario(
        existenciaActual: 2.5,
        cantidadDevuelta: 0.45,
      );
      expect(mov.existenciaAnterior, 2.5);
      expect(mov.existenciaNueva, closeTo(2.95, 1e-9));
      expect(mov.cantidad, closeTo(0.45, 1e-9));
    });

    test('la cantidad del Kardex siempre es positiva', () {
      final mov = calcularDevolucionInventario(
        existenciaActual: 0,
        cantidadDevuelta: -4,
      );
      expect(mov.cantidad, 4);
      expect(mov.existenciaNueva, 4);
    });

    test('parte de existencias negativas sin perder la diferencia', () {
      final mov = calcularDevolucionInventario(
        existenciaActual: -2,
        cantidadDevuelta: 5,
      );
      expect(mov.existenciaAnterior, -2);
      expect(mov.existenciaNueva, 3);
    });
  });
}
