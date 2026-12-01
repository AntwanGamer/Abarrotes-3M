import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/backup_service.dart';
import 'package:abarrotes3m/services/sync_service.dart';

void main() {
  group('H08 PK del Kardex', () {
    test('sync usa id_movimiento_inv como PK de tbl_movimientos_inventario', () {
      expect(SyncService.kardexIdColumn, 'id_movimiento_inv');
    });

    test('el respaldo descarta id_movimiento_inv, no id_movimiento', () {
      expect(
        BackupService.obtenerColumnaId('tbl_movimientos_inventario'),
        'id_movimiento_inv',
      );
      expect(
        BackupService.obtenerColumnaId('tbl_movimientos_inventario'),
        SyncService.kardexIdColumn,
      );
    });

    test('todas las tablas del respaldo tienen una PK declarada', () {
      for (final tabla in BackupService.tablasOrdenadas) {
        expect(
          BackupService.obtenerColumnaId(tabla),
          isNot('id'),
          reason: '$tabla cae en el valor por defecto',
        );
      }
    });
  });
}
