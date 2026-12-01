import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/folio_venta.dart';

void main() {
  group('H06 FolioVenta', () {
    test('incluye la terminal y el consecutivo con 6 dígitos', () {
      expect(FolioVenta.formatear('CAJA_01', 1), 'T-CAJA_01-000001');
      expect(FolioVenta.formatear('CAJA_01', 123), 'T-CAJA_01-000123');
    });

    test('dos terminales distintas nunca generan el mismo folio', () {
      expect(FolioVenta.formatear('CAJA_01', 5), isNot(FolioVenta.formatear('CAJA_02', 5)));
      expect(FolioVenta.formatear('CAJA_01', 5), isNot(FolioVenta.formatear('TORTILLERIA', 5)));
    });

    test('el consecutivo es el máximo numérico del sufijo más uno', () {
      final folios = [
        'T-CAJA_01-000007',
        'T-CAJA_01-000012',
        'T-CAJA_01-000009',
      ];
      expect(FolioVenta.siguiente(folios, 'CAJA_01'), 13);
    });

    test('ignora el formato anterior y los folios de otras terminales', () {
      final folios = [
        'T-000123', // formato anterior
        'T-CAJA_02-000500', // otra terminal
        'T-CAJAX01-000900', // `_` no es comodín en la expresión regular
        'T-CAJA_01-000004',
      ];
      expect(FolioVenta.siguiente(folios, 'CAJA_01'), 5);
      expect(FolioVenta.consecutivo('T-000123', 'CAJA_01'), isNull);
      expect(FolioVenta.consecutivo('T-CAJAX01-000900', 'CAJA_01'), isNull);
    });

    test('sin folios previos de la terminal empieza en 1', () {
      expect(FolioVenta.siguiente(['T-000001', 'T-000002'], 'CAJA_01'), 1);
      expect(FolioVenta.siguiente(const [], 'CAJA_01'), 1);
    });

    test('pasa de 999999 sin perder el orden numérico', () {
      expect(FolioVenta.siguiente(['T-CAJA_01-999999', 'T-CAJA_01-000010'], 'CAJA_01'), 1000000);
      expect(FolioVenta.formatear('CAJA_01', 1000000), 'T-CAJA_01-1000000');
    });

    test('normaliza la terminal y el folio cabe en VARCHAR(20)', () {
      expect(FolioVenta.prefijo(' caja 1 '), 'T-CAJA_1-');
      expect(FolioVenta.prefijo(''), 'T-CAJA-');
      final largo = FolioVenta.formatear('TORTILLERIA_PRINCIPAL', 999999);
      expect(largo.length, lessThanOrEqualTo(FolioVenta.largoColumna));
      expect(largo, startsWith('T-TORTILLERIA-'));
    });

    test('el patrón es el mismo que usa la consulta SQL', () {
      expect(FolioVenta.patron('CAJA_01'), r'^T-CAJA_01-[0-9]+$');
    });
  });
}
