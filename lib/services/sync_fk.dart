import 'dart:developer' as dev;

import 'package:postgres/postgres.dart';

/// Mapeo de una FK hacia su tabla padre.
class FkMapping {
  final String parentTable;
  final String parentIdCol;
  final bool nullable;

  /// Referencia sin restricción FK en el esquema (por ejemplo
  /// `tbl_movimientos_inventario.id_referencia`). Si el padre ya no existe en
  /// la base de origen, el valor se manda como `null` en lugar de detener la fila.
  final bool referenciaSuave;

  const FkMapping({
    required this.parentTable,
    required this.parentIdCol,
    this.nullable = false,
    this.referenciaSuave = false,
  });
}

/// Busca el `uuid_sync` del padre por su id en la base de **origen**.
typedef BuscarUuidPadre = Future<String?> Function(String tabla, String idCol, Object id);

/// Busca el id del padre por su `uuid_sync` en la base de **destino**.
typedef BuscarIdPadre = Future<Object?> Function(String tabla, String idCol, String uuid);

/// Copia al destino el padre con [uuid] de [tabla] cuando todavía no existe
/// ahí; devuelve `true` si quedó guardado.
typedef TraerPadre = Future<bool> Function(String tabla, String uuid);

/// Reglas de FK que dependen del contenido de la fila.
class SyncFk {
  SyncFk._();

  static const String tablaKardex = 'tbl_movimientos_inventario';

  /// Tipos de movimiento cuyo `id_referencia` guarda un `id_venta` (H09).
  static const Set<String> tiposConReferenciaVenta = {'Venta', 'Cancelacion'};

  static const FkMapping referenciaVenta = FkMapping(
    parentTable: 'tbl_ventas',
    parentIdCol: 'id_venta',
    nullable: true,
    referenciaSuave: true,
  );

  /// FKs que se deben traducir para [fila] de [tabla]: las declaradas en
  /// [base] más `id_referencia → tbl_ventas` en el Kardex de ventas y cancelaciones.
  static Map<String, FkMapping> paraFila(
    String tabla,
    Map<String, dynamic> fila,
    Map<String, FkMapping> base,
  ) {
    if (tabla != tablaKardex) return base;
    final tipoRaw = fila['tipo_movimiento'];
    final tipo = tipoRaw is UndecodedBytes ? tipoRaw.asString : tipoRaw?.toString();
    if (!tiposConReferenciaVenta.contains(tipo)) return base;
    return {...base, 'id_referencia': referenciaVenta};
  }
}

/// Traduce los ids de las FK de una fila de una base a la otra, pasando por
/// el `uuid_sync` del padre: id origen → uuid (origen) → id destino.
///
/// Guarda en caché las traducciones exitosas durante un ciclo (una instancia
/// por ciclo de PUSH o de PULL).
class TraductorFk {
  final BuscarUuidPadre uuidEnOrigen;
  final BuscarIdPadre idEnDestino;
  final String etiqueta;

  /// Opcional: si el padre no existe en el destino, se intenta traer
  /// (por ejemplo, un departamento que nunca bajó). Si no se logra, la fila
  /// se omite en este ciclo como antes.
  final TraerPadre? traerPadre;

  final Map<String, Map<String, Object>> _cache = {};

  TraductorFk({
    required this.uuidEnOrigen,
    required this.idEnDestino,
    this.etiqueta = 'SyncFk',
    this.traerPadre,
  });

  /// Reemplaza en [fila] cada FK de [fks] por el id correspondiente en la
  /// base de destino. Devuelve `false` si la fila debe omitirse en este ciclo
  /// porque algún padre todavía no existe en el destino.
  Future<bool> traducir(Map<String, dynamic> fila, Map<String, FkMapping> fks) async {
    for (final entry in fks.entries) {
      final col = entry.key;
      final fk = entry.value;
      final valor = fila[col];

      if (valor == null) {
        if (fk.nullable) continue;
        dev.log('[$etiqueta] ⚠️ FK obligatoria nula: $col');
        return false;
      }

      final cachePadre = _cache.putIfAbsent(fk.parentTable, () => {});
      final clave = valor.toString();
      final enCache = cachePadre[clave];
      if (enCache != null) {
        fila[col] = enCache;
        continue;
      }

      final uuid = await uuidEnOrigen(fk.parentTable, fk.parentIdCol, valor);
      if (uuid == null) {
        if (fk.referenciaSuave) {
          // El padre no existe ni en el origen: referencia colgante.
          dev.log('[$etiqueta] ⚠️ Referencia sin padre en origen, se envía nula: '
              '${fk.parentTable}.${fk.parentIdCol} = $valor');
          fila[col] = null;
          continue;
        }
        dev.log('[$etiqueta] ⚠️ Padre no encontrado en origen: '
            '${fk.parentTable}.${fk.parentIdCol} = $valor');
        return false;
      }

      var idDestino = await idEnDestino(fk.parentTable, fk.parentIdCol, uuid);
      final traer = traerPadre;
      if (idDestino == null && traer != null && await traer(fk.parentTable, uuid)) {
        idDestino = await idEnDestino(fk.parentTable, fk.parentIdCol, uuid);
      }
      if (idDestino == null) {
        dev.log('[$etiqueta] ⚠️ Padre aún no existe en destino: '
            '${fk.parentTable}.uuid_sync = $uuid');
        return false;
      }

      cachePadre[clave] = idDestino;
      fila[col] = idDestino;
    }
    return true;
  }
}
