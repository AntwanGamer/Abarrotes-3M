import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/backup_service.dart';
import 'package:abarrotes3m/services/database_service.dart';
import 'package:abarrotes3m/services/sync_service.dart';

void main() {
  final sync = SyncService.instance;

  tearDown(() {
    sync.syncingParaPruebas = false;
    while (sync.enPausa) {
      sync.reanudar();
    }
  });

  group('H01 pausa de la sincronización', () {
    test('con la pausa activa syncNow sale sin hacer PUSH ni PULL', () async {
      await sync.pausar();
      expect(sync.enPausa, isTrue);
      // Sin init() el servicio no tiene base de datos: si syncNow intentara
      // sincronizar, fallaría. Debe salir antes de tocarla.
      await expectLater(sync.syncNow(), completes);
      expect(sync.isSyncing, isFalse);
    });

    test('reanudar quita la pausa; las pausas anidadas se cuentan', () async {
      await sync.pausar();
      await sync.pausar();
      sync.reanudar();
      expect(sync.enPausa, isTrue);
      sync.reanudar();
      expect(sync.enPausa, isFalse);
      sync.reanudar(); // de más: no debe dejar el contador negativo
      expect(sync.enPausa, isFalse);
    });

    test('pausar espera a que termine un ciclo en curso', () async {
      sync.syncingParaPruebas = true;
      var termino = false;
      final f = sync
          .pausar(intervalo: const Duration(milliseconds: 5))
          .then((_) => termino = true);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(termino, isFalse);
      expect(sync.enPausa, isTrue);

      sync.syncingParaPruebas = false;
      await f;
      expect(termino, isTrue);
      expect(sync.enPausa, isTrue);
    });

    test('si el ciclo no termina a tiempo, lanza y deshace su pausa', () async {
      sync.syncingParaPruebas = true;
      await expectLater(
        sync.pausar(
          maxEspera: const Duration(milliseconds: 20),
          intervalo: const Duration(milliseconds: 5),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(sync.enPausa, isFalse);
    });

    test('la restauración libera la pausa aunque falle', () async {
      final backup = BackupService(DatabaseService.instance);
      // Sin base local conectada, la restauración en Local falla.
      await expectLater(
        backup.restaurarRespaldo(
          backupData: {
            'tablas': {
              'tbl_usuarios': [
                {'uuid_sync': 'u1'},
              ],
            },
          },
          destino: 'Local',
        ),
        throwsA(anything),
      );
      expect(sync.enPausa, isFalse);
    });

    test('la restauración libera la pausa al terminar con éxito', () async {
      final backup = BackupService(DatabaseService.instance);
      // Sin destino válido no se restaura nada, pero pasa por pausar/reanudar.
      await backup.restaurarRespaldo(backupData: {'tablas': <String, dynamic>{}}, destino: 'Ninguno');
      expect(sync.enPausa, isFalse);
    });
  });
}
