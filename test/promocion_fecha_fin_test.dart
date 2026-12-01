import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/promocion.dart';

Map<String, dynamic> _fila({Object? fechaFin}) => {
      'id_promocion': 1,
      'nombre_promocion': '3x2 refresco',
      'id_producto': 10,
      'tipo_promocion': 'Multiple',
      'cantidad_minima': 3,
      'cantidad_paga': 2,
      'valor_descuento': 0,
      'fecha_inicio': '2026-01-01',
      'fecha_fin': fechaFin,
      'estatus': 'Activo',
      'fecha_registro': '2026-01-01T00:00:00',
      'fecha_actualizacion': '2026-01-01T00:00:00',
      'uuid_sync': 'uuid-promo',
      'sincronizado': true,
    };

void main() {
  group('H14 Promocion.fromMap', () {
    test('fecha_fin nula se conserva como null (no vence)', () {
      final p = Promocion.fromMap(_fila(fechaFin: null));
      expect(p.fechaFin, isNull);
      expect(p.fechaInicio, DateTime(2026, 1, 1));
    });

    test('fecha_fin con valor se lee normalmente', () {
      final p = Promocion.fromMap(_fila(fechaFin: '2026-12-31'));
      expect(p.fechaFin, DateTime(2026, 12, 31));
    });

    test('acepta DateTime directo de PostgreSQL', () {
      final p = Promocion.fromMap(_fila(fechaFin: DateTime(2027, 2, 1)));
      expect(p.fechaFin, DateTime(2027, 2, 1));
    });
  });
}
