import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/screens/corte_view.dart';
import 'package:abarrotes3m/services/sync_service.dart';

void main() {
  group('H02 sincronización al cerrar el turno', () {
    test('mensaje cuando todo quedó en la nube', () {
      final m = mensajeCierreTurno(sincronizado: true, diferencia: r'$0.00');
      expect(m, startsWith('Turno cerrado y sincronizado con la nube'));
      expect(m, contains(r'$0.00'));
    });

    test('mensaje cuando quedan pendientes o no hay conexión', () {
      final m = mensajeCierreTurno(sincronizado: false, diferencia: r'-$5.00');
      expect(m, startsWith('Turno cerrado. Quedan datos pendientes de subir'));
      expect(m, contains('se enviarán al recuperar conexión'));
      expect(m, contains(r'-$5.00'));
    });

    test('verifica las tablas del corte, ventas y movimientos de caja', () {
      expect(
        SyncService.tablasCierreCorte,
        ['tbl_cortes_caja', 'tbl_ventas', 'tbl_movimientos_caja'],
      );
    });

    test('un fallo de sincronización no lanza: devuelve false', () async {
      // Sin base de datos inicializada todo falla; el cierre no debe romperse.
      final ok = await SyncService.instance.sincronizarYVerificar(
        SyncService.tablasCierreCorte,
        limite: const Duration(milliseconds: 50),
      );
      expect(ok, isFalse);
    });
  });
}
