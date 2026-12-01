import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/sync_service.dart';
import 'package:abarrotes3m/services/sync_fk.dart';

/// Simula dos bases con ids distintos para los mismos registros (por uuid_sync).
class _BasesFalsas {
  /// tabla → id → uuid en la base de origen (Supabase en el PULL).
  final Map<String, Map<Object, String>> origen;

  /// tabla → uuid → id en la base de destino (local en el PULL).
  final Map<String, Map<String, Object>> destino;

  int consultasOrigen = 0;
  int consultasDestino = 0;

  _BasesFalsas(this.origen, this.destino);

  TraductorFk traductor() => TraductorFk(
        uuidEnOrigen: (t, _, id) async {
          consultasOrigen++;
          return origen[t]?[id];
        },
        idEnDestino: (t, _, uuid) async {
          consultasDestino++;
          return destino[t]?[uuid];
        },
      );
}

void main() {
  group('H09 TraductorFk', () {
    late _BasesFalsas bases;

    setUp(() {
      // La venta "uuid-v1" es la 900 en Supabase y la 12 en local.
      bases = _BasesFalsas(
        {
          'tbl_ventas': {900: 'uuid-v1', 901: 'uuid-v2'},
          'tbl_productos': {50: 'uuid-p1'},
        },
        {
          'tbl_ventas': {'uuid-v1': 12},
          'tbl_productos': {'uuid-p1': 7},
        },
      );
    });

    test('el detalle queda ligado a la venta local correcta', () async {
      final fila = <String, dynamic>{'id_venta': 900, 'id_producto': 50, 'id_promocion': null};
      final ok = await bases.traductor().traducir(fila, SyncService.fkPorTabla['tbl_detalle_ventas']!);
      expect(ok, isTrue);
      expect(fila['id_venta'], 12);
      expect(fila['id_producto'], 7);
      expect(fila['id_promocion'], isNull);
    });

    test('omite la fila si el padre aún no existe en local', () async {
      final fila = <String, dynamic>{'id_venta': 901, 'id_forma_pago': 1};
      final fks = {'id_venta': SyncService.fkPorTabla['tbl_pagos_venta']!['id_venta']!};
      expect(await bases.traductor().traducir(fila, fks), isFalse);
    });

    test('trae el padre que falta en local y liga la fila', () async {
      // "Bebidas Hielera" existe en la nube (id 14) pero nunca bajó a local.
      bases.origen['tbl_departamentos'] = {14: 'uuid-d14'};
      final traidos = <String>[];
      final t = TraductorFk(
        uuidEnOrigen: (tabla, _, id) async => bases.origen[tabla]?[id],
        idEnDestino: (tabla, _, uuid) async => bases.destino[tabla]?[uuid],
        traerPadre: (tabla, uuid) async {
          traidos.add('$tabla/$uuid');
          (bases.destino[tabla] ??= {})[uuid] = 30; // queda guardado con id local 30
          return true;
        },
      );
      final fila = <String, dynamic>{'id_departamento': 14};
      final ok = await t.traducir(fila, SyncService.fkPorTabla['tbl_productos']!);
      expect(ok, isTrue);
      expect(fila['id_departamento'], 30);
      expect(traidos, ['tbl_departamentos/uuid-d14']);
    });

    test('si no se puede traer el padre, la fila se omite como antes', () async {
      bases.origen['tbl_departamentos'] = {14: 'uuid-d14'};
      final t = TraductorFk(
        uuidEnOrigen: (tabla, _, id) async => bases.origen[tabla]?[id],
        idEnDestino: (tabla, _, uuid) async => bases.destino[tabla]?[uuid],
        traerPadre: (_, _) async => false,
      );
      final fila = <String, dynamic>{'id_departamento': 14};
      expect(await t.traducir(fila, SyncService.fkPorTabla['tbl_productos']!), isFalse);
    });

    test('omite la fila si una FK obligatoria viene nula', () async {
      final fila = <String, dynamic>{'id_venta': null};
      final fks = {'id_venta': SyncService.fkPorTabla['tbl_pagos_venta']!['id_venta']!};
      expect(await bases.traductor().traducir(fila, fks), isFalse);
    });

    test('cachea las traducciones durante el ciclo', () async {
      final t = bases.traductor();
      final fks = {'id_venta': SyncService.fkPorTabla['tbl_pagos_venta']!['id_venta']!};
      for (var i = 0; i < 5; i++) {
        final fila = <String, dynamic>{'id_venta': 900};
        expect(await t.traducir(fila, fks), isTrue);
        expect(fila['id_venta'], 12);
      }
      expect(bases.consultasOrigen, 1);
      expect(bases.consultasDestino, 1);
    });

    test('Kardex de Venta/Cancelacion traduce id_referencia a la venta local', () async {
      for (final tipo in ['Venta', 'Cancelacion']) {
        final fila = <String, dynamic>{
          'id_producto': 50,
          'id_usuario': null,
          'tipo_movimiento': tipo,
          'id_referencia': 900,
        };
        final fks = SyncFk.paraFila(
          'tbl_movimientos_inventario',
          fila,
          {'id_producto': SyncService.fkPorTabla['tbl_movimientos_inventario']!['id_producto']!},
        );
        expect(fks.keys, contains('id_referencia'));
        expect(await bases.traductor().traducir(fila, fks), isTrue);
        expect(fila['id_referencia'], 12, reason: tipo);
        expect(fila['id_producto'], 7);
      }
    });

    test('Kardex de otros tipos deja id_referencia como viene', () {
      final fila = <String, dynamic>{'tipo_movimiento': 'Ajuste', 'id_referencia': 900};
      final fks = SyncFk.paraFila(
        'tbl_movimientos_inventario',
        fila,
        SyncService.fkPorTabla['tbl_movimientos_inventario']!,
      );
      expect(fks.keys, isNot(contains('id_referencia')));
    });

    test('id_referencia sin venta en origen se manda nula sin detener la fila', () async {
      final fila = <String, dynamic>{'tipo_movimiento': 'Venta', 'id_referencia': 12345};
      final fks = SyncFk.paraFila('tbl_movimientos_inventario', fila, const {});
      expect(await bases.traductor().traducir(fila, fks), isTrue);
      expect(fila['id_referencia'], isNull);
    });
  });

  group('H09 FKs declaradas para el PULL', () {
    test('cada tabla del PULL usa las mismas FKs que el PUSH', () {
      for (final c in SyncService.tablasPull) {
        expect(c.fkMappings, same(SyncService.fkPorTabla[c.table] ?? c.fkMappings));
      }
    });

    test('toda columna FK declarada viaja en las columnas del PULL', () {
      for (final c in SyncService.tablasPull) {
        for (final col in c.fkMappings.keys) {
          expect(c.updateColumns, contains(col), reason: '${c.table}.$col');
        }
      }
    });

    test('las tablas con FK conocidas tienen su mapeo', () {
      final det = SyncService.tablasPull.firstWhere((c) => c.table == 'tbl_detalle_ventas');
      expect(det.fkMappings.keys, containsAll(['id_venta', 'id_producto', 'id_promocion']));
      final kardex = SyncService.tablasPull.firstWhere((c) => c.table == 'tbl_movimientos_inventario');
      expect(kardex.fkMappings.keys, containsAll(['id_producto', 'id_usuario']));
    });
  });
}
