import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/backup_service.dart';
import 'package:abarrotes3m/services/sync_service.dart';

PullConfig _config(String tabla) =>
    SyncService.tablasPull.firstWhere((c) => c.table == tabla);

void main() {
  group('Configuración del PULL', () {
    test('H10: tbl_detalle_ventas se descarga en forma incremental por fecha_registro', () {
      final det = _config('tbl_detalle_ventas');
      expect(det.timestampColumn, 'fecha_registro');
      expect(det.updateColumns, contains('fecha_registro'));
    });

    test('ninguna tabla se descarga completa en cada ciclo', () {
      for (final c in SyncService.tablasPull) {
        expect(c.timestampColumn, isNotNull, reason: '${c.table} no tiene columna de tiempo');
      }
    });

    test('la columna de tiempo de cada tabla viaja en sus columnas', () {
      for (final c in SyncService.tablasPull) {
        expect(c.updateColumns, contains(c.timestampColumn),
            reason: '${c.table} no incluye ${c.timestampColumn}');
      }
    });

    test('el PULL cubre las 14 tablas del respaldo en el mismo orden', () {
      expect(
        SyncService.tablasPull.map((c) => c.table).toList(),
        BackupService.tablasOrdenadas,
      );
    });
  });
}
