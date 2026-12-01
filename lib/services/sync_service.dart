import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'database_service.dart';
import 'sync_fk.dart';
import 'sync_marca_tiempo.dart';

export 'sync_fk.dart' show FkMapping;

/// Motor de sincronización bidireccional entre PostgreSQL local y Supabase.
///
/// Funciona como un singleton con un [Timer.periodic] cada 30 segundos.
/// También expone [syncNow] para disparar manualmente.
///
/// ## Flujo de sincronización:
/// 1. **Detección de conexión**: Ping ligero a Supabase.
/// 2. **PUSH (Local → Supabase)**: Sube registros con `sincronizado = false`.
/// 3. **PULL (Supabase → Local)**: Baja cambios desde `last_pull_timestamp`.
class SyncService {
  static SyncService? _instance;
  static SyncService get instance {
    _instance ??= SyncService._();
    return _instance!;
  }

  SyncService._();

  /// Llave primaria real de `tbl_movimientos_inventario` (H08). La columna
  /// `id_movimiento` es otra, nullable y sin secuencia; no debe usarse como PK.
  static const String kardexIdColumn = 'id_movimiento_inv';

  /// Llaves únicas naturales por tabla. Si la base local y Supabase tienen
  /// el mismo registro con distinto `uuid_sync`, el PULL adopta el de Supabase
  /// y el PUSH resuelve la colisión sin abortar la tabla.
  static const Map<String, String> llavesUnicasPorTabla = {
    'tbl_usuarios': 'nombre_usuario',
    'tbl_departamentos': 'nombre_departamento',
    'tbl_formas_pago': 'nombre_forma_pago',
    'tbl_productos': 'codigo_barras',
    'tbl_ventas': 'folio_ticket',
  };

  /// FKs de cada tabla hacia su padre. Las usan el PUSH (id local → nube) y
  /// el PULL (id nube → local, H09), siempre pasando por el `uuid_sync` del padre.
  static const Map<String, Map<String, FkMapping>> fkPorTabla = {
    'tbl_productos': {
      'id_departamento': FkMapping(parentTable: 'tbl_departamentos', parentIdCol: 'id_departamento'),
    },
    'tbl_cortes_caja': {
      'id_usuario': FkMapping(parentTable: 'tbl_usuarios', parentIdCol: 'id_usuario'),
    },
    'tbl_promociones': {
      'id_producto': FkMapping(parentTable: 'tbl_productos', parentIdCol: 'id_producto'),
    },
    'tbl_movimientos_caja': {
      'id_corte': FkMapping(parentTable: 'tbl_cortes_caja', parentIdCol: 'id_corte'),
      'id_usuario': FkMapping(parentTable: 'tbl_usuarios', parentIdCol: 'id_usuario'),
    },
    'tbl_ventas': {
      'id_usuario': FkMapping(parentTable: 'tbl_usuarios', parentIdCol: 'id_usuario'),
      'id_cliente': FkMapping(parentTable: 'tbl_clientes', parentIdCol: 'id_cliente', nullable: true),
      'id_corte': FkMapping(parentTable: 'tbl_cortes_caja', parentIdCol: 'id_corte', nullable: true),
    },
    'tbl_detalle_ventas': {
      'id_venta': FkMapping(parentTable: 'tbl_ventas', parentIdCol: 'id_venta'),
      'id_producto': FkMapping(parentTable: 'tbl_productos', parentIdCol: 'id_producto'),
      'id_promocion': FkMapping(parentTable: 'tbl_promociones', parentIdCol: 'id_promocion', nullable: true),
    },
    'tbl_pagos_venta': {
      'id_venta': FkMapping(parentTable: 'tbl_ventas', parentIdCol: 'id_venta'),
      'id_forma_pago': FkMapping(parentTable: 'tbl_formas_pago', parentIdCol: 'id_forma_pago'),
    },
    'tbl_abonos_clientes': {
      'id_cliente': FkMapping(parentTable: 'tbl_clientes', parentIdCol: 'id_cliente'),
      'id_usuario': FkMapping(parentTable: 'tbl_usuarios', parentIdCol: 'id_usuario'),
      'id_corte': FkMapping(parentTable: 'tbl_cortes_caja', parentIdCol: 'id_corte', nullable: true),
      'id_forma_pago': FkMapping(parentTable: 'tbl_formas_pago', parentIdCol: 'id_forma_pago'),
    },
    'tbl_movimientos_inventario': {
      'id_producto': FkMapping(parentTable: 'tbl_productos', parentIdCol: 'id_producto'),
      'id_usuario': FkMapping(parentTable: 'tbl_usuarios', parentIdCol: 'id_usuario'),
    },
  };

  /// Tablas a bajar en orden de dependencias (14 tablas).
  static const List<PullConfig> tablasPull = [
    PullConfig('tbl_usuarios', 'id_usuario', [
      'nombre_completo', 'nombre_usuario', 'hash_password', 'permisos_ventanas',
      'ultimo_acceso', 'estatus', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_departamentos', 'id_departamento', [
      'nombre_departamento', 'estatus', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_clientes', 'id_cliente', [
      'nombre', 'telefono', 'tiene_limite_credito', 'limite_credito', 'saldo_actual',
      'estatus', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_formas_pago', 'id_forma_pago', [
      'nombre_forma_pago', 'estatus', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_configuracion', 'id_configuracion', [
      'nombre_negocio', 'direccion_negocio', 'telefono_negocio', 'rfc_negocio',
      'encabezado_extra', 'mensaje_ticket', 'pie_ticket_extra', 'logo_base64',
      'lineas_superior', 'lineas_inferior', 'incluir_precio_unitario',
      'descripcion_completa', 'imprimir_datos_cliente', 'imprimir_ticket',
      'fecha_registro', 'fecha_actualizacion', 'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_productos', 'id_producto', [
      'codigo_barras', 'descripcion', 'id_departamento', 'tipo_venta',
      'precio_costo', 'precio_venta', 'precio_mayoreo', 'cantidad_mayoreo',
      'usa_inventario', 'existencia', 'inventario_minimo', 'inventario_maximo',
      'aplica_iva', 'tasa_iva', 'estatus', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_cortes_caja', 'id_corte', [
      'id_usuario', 'fecha_apertura', 'fecha_cierre', 'fondo_inicial',
      'total_ventas', 'total_entradas', 'total_salidas', 'efectivo_esperado',
      'efectivo_contado', 'diferencia', 'estatus_corte',
      'fecha_registro', 'fecha_actualizacion', 'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_promociones', 'id_promocion', [
      'nombre_promocion', 'id_producto', 'tipo_promocion', 'cantidad_minima',
      'cantidad_paga', 'valor_descuento', 'fecha_inicio', 'fecha_fin',
      'estatus', 'fecha_registro', 'fecha_actualizacion', 'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_movimientos_caja', 'id_movimiento_caja', [
      'id_corte', 'id_usuario', 'tipo_movimiento', 'monto', 'concepto',
      'fecha_registro', 'sincronizado', 'terminal_origen',
    ], timestampColumn: 'fecha_registro'),
    PullConfig('tbl_ventas', 'id_venta', [
      'folio_ticket', 'id_usuario', 'id_cliente', 'id_corte', 'fecha_venta',
      'subtotal', 'descuento', 'iva', 'total', 'es_credito', 'estatus_venta',
      'motivo_cancelacion', 'fecha_registro', 'fecha_actualizacion',
      'sincronizado', 'terminal_origen',
    ]),
    PullConfig('tbl_detalle_ventas', 'id_detalle_venta', [
      'id_venta', 'id_producto', 'id_promocion', 'descripcion_producto',
      'cantidad', 'precio_unitario', 'costo_unitario', 'descuento', 'importe',
      'fecha_registro', 'sincronizado', 'terminal_origen',
    ], timestampColumn: 'fecha_registro'),
    PullConfig('tbl_pagos_venta', 'id_pago_venta', [
      'id_venta', 'id_forma_pago', 'monto', 'cambio',
      'fecha_registro', 'sincronizado', 'terminal_origen',
    ], timestampColumn: 'fecha_registro'),
    PullConfig('tbl_abonos_clientes', 'id_abono', [
      'id_cliente', 'id_usuario', 'id_corte', 'id_forma_pago', 'monto',
      'saldo_posterior', 'fecha_registro', 'sincronizado', 'terminal_origen',
    ], timestampColumn: 'fecha_registro'),
    PullConfig('tbl_movimientos_inventario', kardexIdColumn, [
      'id_producto', 'id_usuario', 'tipo_movimiento', 'cantidad',
      'existencia_anterior', 'existencia_nueva', 'id_referencia', 'motivo',
      'fecha_registro', 'sincronizado', 'terminal_origen',
    ], timestampColumn: 'fecha_registro'),
  ];

  late final DatabaseService _db;
  late TraductorFk _traductorPush;
  late TraductorFk _traductorPull;

  /// Padres que se están trayendo bajo demanda en este ciclo (evita ciclos).
  final Set<String> _padresEnCurso = <String>{};

  /// Profundidad máxima al traer padres encadenados (detalle → producto → departamento).
  static const int profundidadMaximaPadres = 5;
  Timer? _timer;
  bool _syncing = false;

  /// Número de pausas activas (H01). Mientras sea mayor que cero,
  /// [syncNow] no ejecuta PUSH ni PULL. Es un contador para tolerar pausas
  /// anidadas: cada [pausar] exitoso debe cerrarse con un [reanudar].
  int _pausas = 0;

  /// Indica si hay una sincronización en progreso.
  bool get isSyncing => _syncing;

  /// Indica si la sincronización está pausada (por ejemplo, durante una restauración).
  bool get enPausa => _pausas > 0;

  @visibleForTesting
  set syncingParaPruebas(bool valor) => _syncing = valor;

  /// Última vez que se completó una sincronización exitosa.
  DateTime? lastSyncTime;

  // ---------------------------------------------------------------------------
  // Inicialización y control del Timer
  // ---------------------------------------------------------------------------

  /// Inicia el servicio de sincronización.
  /// Debe llamarse una sola vez después de [DatabaseService.init].
  void init(DatabaseService db) {
    _db = db;

    if (_db.isCloudOnlyMode) {
      dev.log('[SyncService] ℹ️ Modo Solo Nube activo: se desactivan ciclos automáticos PUSH/PULL.');
      return;
    }

    // Timer periódico cada 30 segundos
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      syncNow();
    });

    dev.log('[SyncService] ✅ Iniciado con timer de 30 segundos.');

    // Ejecutar una primera sincronización inmediata
    syncNow();
  }

  /// Pausa la sincronización y **espera** a que termine un ciclo en curso.
  ///
  /// Si el ciclo no termina en [maxEspera], deshace esta pausa y lanza
  /// [TimeoutException], para no operar sobre datos que se están sincronizando.
  Future<void> pausar({
    Duration maxEspera = const Duration(seconds: 60),
    Duration intervalo = const Duration(milliseconds: 100),
  }) async {
    _pausas++;
    dev.log('[SyncService] ⏸️ Sincronización en pausa ($_pausas).');
    final limite = DateTime.now().add(maxEspera);
    while (_syncing) {
      if (DateTime.now().isAfter(limite)) {
        reanudar();
        throw TimeoutException(
          'La sincronización en curso no terminó a tiempo. Intente de nuevo en unos momentos.',
          maxEspera,
        );
      }
      await Future<void>.delayed(intervalo);
    }
  }

  /// Quita una pausa puesta con [pausar].
  void reanudar() {
    if (_pausas == 0) return;
    _pausas--;
    dev.log('[SyncService] ▶️ Pausa liberada (quedan $_pausas).');
  }

  /// Tablas que deben quedar arriba al cerrar un turno (H02).
  static const List<String> tablasCierreCorte = [
    'tbl_cortes_caja',
    'tbl_ventas',
    'tbl_movimientos_caja',
  ];

  /// Cuenta los registros locales con `sincronizado = FALSE` en [tablas].
  Future<int> contarPendientes(List<String> tablas) async {
    var total = 0;
    for (final t in tablas) {
      final r = await _db.query('SELECT COUNT(*) AS c FROM $t WHERE sincronizado = FALSE');
      if (r.isNotEmpty) {
        final c = r.first.toColumnMap()['c'];
        total += c is int ? c : int.tryParse('$c') ?? 0;
      }
    }
    return total;
  }

  /// Ejecuta un ciclo de sincronización con tiempo máximo [limite] y devuelve
  /// `true` si después no quedan pendientes en [tablas] (H02).
  ///
  /// Nunca lanza: sin conexión, en pausa, por tiempo o por error devuelve `false`.
  /// Si ya hay un ciclo en curso, espera a que termine (dentro del mismo
  /// límite) y luego lanza uno nuevo para incluir lo recién guardado.
  Future<bool> sincronizarYVerificar(
    List<String> tablas, {
    Duration limite = const Duration(seconds: 30),
  }) async {
    try {
      if (_db.isCloudOnlyMode) return false;
      final fin = DateTime.now().add(limite);
      while (_syncing && DateTime.now().isBefore(fin)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final restante = fin.difference(DateTime.now());
      if (restante > Duration.zero) {
        await syncNow().timeout(restante);
      }
    } on TimeoutException {
      dev.log('[SyncService] ⏱️ La sincronización del cierre superó ${limite.inSeconds} s.');
    } catch (e) {
      dev.log('[SyncService] ❌ Error al sincronizar el cierre: $e');
    }
    try {
      return await contarPendientes(tablas) == 0;
    } catch (e) {
      dev.log('[SyncService] ❌ No se pudieron contar pendientes: $e');
      return false;
    }
  }

  /// Detiene el timer de sincronización.
  void dispose() {
    _timer?.cancel();
    _timer = null;
    dev.log('[SyncService] Timer detenido.');
  }

  // ---------------------------------------------------------------------------
  // Sincronización manual
  // ---------------------------------------------------------------------------

  /// Ejecuta un ciclo completo de sincronización (PUSH + PULL).
  /// Si ya hay una sincronización en curso, no hace nada.
  Future<void> syncNow() async {
    if (enPausa) {
      dev.log('[SyncService] ⏸️ Sincronización en pausa, saltando...');
      return;
    }

    if (_db.isCloudOnlyMode) {
      dev.log('[SyncService] ⏭️ Modo Solo Nube: sincronización local omitida.');
      return;
    }

    if (_syncing) {
      dev.log('[SyncService] ⏭️ Sincronización ya en curso, saltando...');
      return;
    }

    _syncing = true;

    try {
      // 1. Verificar conectividad real
      final reachable = await _db.isSupabaseReachable();
      if (!reachable) {
        dev.log('[SyncService] 📡 Sin conexión a Supabase, abortando silenciosamente.');
        return;
      }

      dev.log('[SyncService] 🔄 Iniciando sincronización...');

      // 2. PUSH: Local → Supabase
      await _push();

      // 3. PULL: Supabase → Local
      await _pull();

      lastSyncTime = DateTime.now();
      dev.log('[SyncService] ✅ Sincronización completada a las $lastSyncTime');
    } catch (e) {
      dev.log('[SyncService] ❌ Error en sincronización: $e');
    } finally {
      _syncing = false;
    }
  }

  // ---------------------------------------------------------------------------
  // PUSH: Local → Supabase
  // ---------------------------------------------------------------------------

  /// Sube registros locales con `sincronizado = false` a Supabase,
  /// respetando el orden de dependencias de FK.
  Future<void> _push() async {
    dev.log('[SyncService] ⬆️ PUSH iniciado (14 tablas)...');
    _traductorPush = TraductorFk(
      uuidEnOrigen: _uuidLocal,
      idEnDestino: _idRemoto,
      etiqueta: 'SyncService PUSH',
    );

    // Nivel 1: Tablas catálogo/maestras sin FK externas
    await _pushTable(table: 'tbl_usuarios', idColumn: 'id_usuario', uuidColumn: 'uuid_sync');
    await _pushTable(table: 'tbl_departamentos', idColumn: 'id_departamento', uuidColumn: 'uuid_sync');
    await _pushTable(table: 'tbl_clientes', idColumn: 'id_cliente', uuidColumn: 'uuid_sync');
    await _pushTable(table: 'tbl_formas_pago', idColumn: 'id_forma_pago', uuidColumn: 'uuid_sync');
    await _pushTable(table: 'tbl_configuracion', idColumn: 'id_configuracion', uuidColumn: 'uuid_sync');

    // Nivel 2: Productos y Cortes de Caja
    await _pushTableWithFk(
      table: 'tbl_productos',
      idColumn: 'id_producto',
    );
    await _pushTableWithFk(
      table: 'tbl_cortes_caja',
      idColumn: 'id_corte',
    );

    // Nivel 3: Promociones, Movimientos de Caja y Ventas
    await _pushTableWithFk(
      table: 'tbl_promociones',
      idColumn: 'id_promocion',
    );
    await _pushTableWithFk(
      table: 'tbl_movimientos_caja',
      idColumn: 'id_movimiento_caja',
    );
    await _pushTableWithFk(
      table: 'tbl_ventas',
      idColumn: 'id_venta',
    );

    // Nivel 4: Detalle de Ventas, Pagos de Venta, Abonos y Kardex
    await _pushTableWithFk(
      table: 'tbl_detalle_ventas',
      idColumn: 'id_detalle_venta',
    );
    await _pushTableWithFk(
      table: 'tbl_pagos_venta',
      idColumn: 'id_pago_venta',
    );
    await _pushTableWithFk(
      table: 'tbl_abonos_clientes',
      idColumn: 'id_abono',
    );
    await _pushTableWithFk(
      table: 'tbl_movimientos_inventario',
      idColumn: kardexIdColumn,
    );

    dev.log('[SyncService] ⬆️ PUSH completado.');
  }

  /// Sube registros de una tabla sin FK externas (roles, categorías, clientes).
  Future<void> _pushTable({
    required String table,
    required String idColumn,
    required String uuidColumn,
  }) async {
    try {
      // Consultar registros no sincronizados en local
      final result = await _db.query(
        'SELECT * FROM $table WHERE sincronizado = FALSE',
      );

      if (result.isEmpty) return;

      dev.log('[SyncService] ⬆️ $table: ${result.length} registros pendientes');

      for (final row in result) {
        final map = Map<String, dynamic>.from(row.toColumnMap());
        final uuid = map[uuidColumn] as String;

        // Remover el ID local para evitar colisiones de BIGSERIAL
        map.remove(idColumn);

        // Sanitizar y preparar los datos para Supabase
        final datosParaSupabase = _prepararParaSupabase(map);

        // Upsert por uuid_sync en Supabase (resolviendo colisión por llave única si aplica)
        await _upsertEnSupabase(
          table: table,
          datos: datosParaSupabase,
          uuidColumn: uuidColumn,
          localUuid: uuid,
        );
      }
    } catch (e) {
      dev.log('[SyncService] ❌ Error en PUSH $table: $e');
    }
  }

  /// Sube una fila a Supabase por `uuid_sync` y la marca como sincronizada.
  /// Si Supabase reporta colisión de llave única natural (`23505`), adopta
  /// el `uuid_sync` remoto en local para evitar choques de catálogos/seeds.
  Future<void> _upsertEnSupabase({
    required String table,
    required Map<String, dynamic> datos,
    required String uuidColumn,
    required String localUuid,
  }) async {
    var uuidFinal = localUuid;
    try {
      await _db.supabase.from(table).upsert(
        datos,
        onConflict: uuidColumn,
      );
    } on PostgrestException catch (e) {
      final uniqueCol = llavesUnicasPorTabla[table];
      final uniqueVal = uniqueCol != null ? datos[uniqueCol] : null;
      if (e.code == '23505' && uniqueCol != null && uniqueVal != null) {
        final existente = await _db.supabase
            .from(table)
            .select(uuidColumn)
            .eq(uniqueCol, uniqueVal)
            .maybeSingle();
        final remoteUuid = existente?[uuidColumn]?.toString();
        if (remoteUuid != null && remoteUuid.isNotEmpty) {
          await _db.query(
            'UPDATE $table SET $uuidColumn = @remoteUuid::uuid, sincronizado = TRUE WHERE $uuidColumn = @localUuid::uuid',
            params: {'remoteUuid': remoteUuid, 'localUuid': localUuid},
          );
          dev.log('[SyncService] 🔁 PUSH $table: adoptado uuid_sync remoto ($remoteUuid) para $uniqueCol=$uniqueVal');
          return;
        }
      }
      rethrow;
    }

    await _db.query(
      'UPDATE $table SET sincronizado = TRUE WHERE $uuidColumn = @uuid::uuid',
      params: {'uuid': uuidFinal},
    );
  }

  /// Sube registros de una tabla que tiene FK hacia otras tablas.
  /// Resuelve cada FK local buscando el uuid_sync del padre en Supabase.
  Future<void> _pushTableWithFk({
    required String table,
    required String idColumn,
  }) async {
    final fkMappings = fkPorTabla[table] ?? const <String, FkMapping>{};
    try {
      final result = await _db.query(
        'SELECT * FROM $table WHERE sincronizado = FALSE',
      );

      if (result.isEmpty) return;

      dev.log('[SyncService] ⬆️ $table: ${result.length} registros pendientes (con FK)');

      for (final row in result) {
        final map = Map<String, dynamic>.from(row.toColumnMap());
        final uuid = map['uuid_sync'] as String;

        // Remover el ID local
        map.remove(idColumn);

        // Resolver cada FK: id local → uuid_sync del padre local → id en Supabase.
        final fkResuelta = await _traductorPush.traducir(
          map,
          SyncFk.paraFila(table, map, fkMappings),
        );

        if (!fkResuelta) {
          dev.log('[SyncService] ⏭️ Saltando registro de $table (FK no resuelta): $uuid');
          continue;
        }

        // Sanitizar y preparar los datos para Supabase
        final datosParaSupabase = _prepararParaSupabase(map);

        // Upsert en Supabase (resolviendo colisión por llave única si aplica)
        await _upsertEnSupabase(
          table: table,
          datos: datosParaSupabase,
          uuidColumn: 'uuid_sync',
          localUuid: uuid,
        );
      }
    } catch (e) {
      dev.log('[SyncService] ❌ Error en PUSH $table: $e');
    }
  }

  /// Sanitiza y prepara una fila de PostgreSQL local para enviarse a Supabase:
  /// 1. Si value is [UndecodedBytes]: convierte con [asString] (decodifica ENUMs como `estatus`).
  /// 2. Si value is [DateTime]: convierte con [toIso8601String] (serializable en JSON).
  /// 3. Garantiza que la columna [sincronizado] se envíe como `true` a la nube.
  /// 4. Si contiene [permisos_ventanas] en formato String, lo decodifica a Map para jsonb.
  Map<String, dynamic> _prepararParaSupabase(Map<String, dynamic> row) {
    final sanitizado = <String, dynamic>{};

    for (final entry in row.entries) {
      final key = entry.key;
      final value = entry.value;

      if (key == 'sincronizado') {
        sanitizado[key] = true;
      } else if (value is UndecodedBytes) {
        sanitizado[key] = value.asString;
      } else if (value is DateTime) {
        sanitizado[key] = value.toIso8601String();
      } else if (key == 'permisos_ventanas' && value is String) {
        try {
          sanitizado[key] = jsonDecode(value);
        } catch (_) {
          sanitizado[key] = value;
        }
      } else {
        sanitizado[key] = value;
      }
    }

    sanitizado['sincronizado'] = true;
    return sanitizado;
  }

  // ---------------------------------------------------------------------------
  // PULL: Supabase → Local
  // ---------------------------------------------------------------------------

  /// Descarga registros modificados en Supabase desde el último pull.
  /// Aplica INSERT ... ON CONFLICT (uuid_sync) DO UPDATE en local.
  Future<void> _pull() async {
    dev.log('[SyncService] ⬇️ PULL iniciado...');

    // H11: la marca se toma ANTES de descargar, para que un cambio hecho en
    // la nube durante este ciclo se vuelva a pedir en el siguiente.
    final inicioCiclo = DateTime.now();

    final prefs = await SharedPreferences.getInstance();
    final guardada = prefs.getString(MarcaPull.clave);
    if (MarcaPull.esFormatoAnterior(guardada)) {
      // Valor viejo en UTC: convertirlo una sola vez a hora local sin zona.
      await prefs.setString(MarcaPull.clave, MarcaPull.formatear(MarcaPull.leer(guardada)!));
    }
    final recuperacionHecha = prefs.getBool(MarcaPull.claveRecuperacion) ?? false;
    if (!recuperacionHecha) {
      dev.log('[SyncService] ♻️ PULL de recuperación: se descarga todo una vez para '
          'recuperar filas que la marca anterior dejó fuera.');
    }
    final lastPull = MarcaPull.paraConsultaConRecuperacion(
      prefs.getString(MarcaPull.clave),
      recuperacionHecha: recuperacionHecha,
    );

    _padresEnCurso.clear();
    _traductorPull = TraductorFk(
      uuidEnOrigen: _uuidRemoto,
      idEnDestino: _idLocal,
      etiqueta: 'SyncService PULL',
      traerPadre: _traerPadreRemoto,
    );

    var cicloCompleto = true;
    DateTime? omitidaMasAntigua;
    for (final config in tablasPull) {
      final r = await _pullTable(config, lastPull);
      if (!r.ok) cicloCompleto = false;
      final o = r.omitidaMasAntigua;
      if (o != null && (omitidaMasAntigua == null || o.isBefore(omitidaMasAntigua))) {
        omitidaMasAntigua = o;
      }
    }

    if (!cicloCompleto) {
      // No avanzar la marca: las tablas con error se reintentan completas
      // desde la marca anterior en el siguiente ciclo.
      dev.log('[SyncService] ⚠️ PULL incompleto; se conserva last_pull_timestamp.');
      return;
    }

    // Las filas omitidas por FK sin resolver (H09) se reintentan en el siguiente ciclo.
    await prefs.setString(
      MarcaPull.clave,
      MarcaPull.paraGuardar(inicioCiclo, omitidaMasAntigua: omitidaMasAntigua),
    );
    if (!recuperacionHecha) {
      await prefs.setBool(MarcaPull.claveRecuperacion, true);
      dev.log('[SyncService] ♻️ PULL de recuperación terminado.');
    }

    dev.log('[SyncService] ⬇️ PULL completado.');
  }

  /// Descarga y aplica registros de una tabla específica.
  /// Indica si hubo un error (para no avanzar `last_pull_timestamp`) y la
  /// fecha de la fila más antigua omitida por FK sin resolver (H09).
  Future<_ResultadoPullTabla> _pullTable(PullConfig config, String lastPull) async {
    DateTime? omitidaMasAntigua;
    try {
      // Consultar registros modificados después del último pull
      final List<dynamic> remoteRows;
      if (config.timestampColumn != null) {
        remoteRows = await _db.supabase
            .from(config.table)
            .select()
            .gt(config.timestampColumn!, lastPull)
            .order(config.timestampColumn!);
      } else {
        remoteRows = await _db.supabase
            .from(config.table)
            .select()
            .order(config.idColumn);
      }

      if (remoteRows.isEmpty) return const _ResultadoPullTabla(true);

      dev.log('[SyncService] ⬇️ ${config.table}: ${remoteRows.length} registros nuevos/actualizados');

      for (final remoteRow in remoteRows) {
        final fila = Map<String, dynamic>.from(remoteRow as Map);
        if (!await _aplicarFilaPull(config, fila)) {
          final ts = config.timestampColumn == null
              ? null
              : MarcaPull.leer(fila[config.timestampColumn]?.toString());
          if (ts != null && (omitidaMasAntigua == null || ts.isBefore(omitidaMasAntigua))) {
            omitidaMasAntigua = ts;
          }
        }
      }
      return _ResultadoPullTabla(true, omitidaMasAntigua);
    } catch (e) {
      dev.log('[SyncService] ❌ Error en PULL ${config.table}: $e');
      return _ResultadoPullTabla(false, omitidaMasAntigua);
    }
  }

  /// Aplica en local una fila descargada de Supabase: traduce sus FK (trayendo
  /// los padres que falten) y hace `INSERT … ON CONFLICT (uuid_sync) DO UPDATE`.
  /// Devuelve `false` si se omitió porque algún padre no se pudo resolver.
  Future<bool> _aplicarFilaPull(PullConfig config, Map<String, dynamic> remoteRow) async {
    final uuid = remoteRow['uuid_sync'] as String;
    final map = Map<String, dynamic>.from(remoteRow);

    // H09: traducir las FK de ids de Supabase a ids locales.
    final fks = SyncFk.paraFila(config.table, map, config.fkMappings);
    if (fks.isNotEmpty && !await _traductorPull.traducir(map, fks)) {
      dev.log('[SyncService] ⏭️ PULL ${config.table}: fila omitida (FK no resuelta): $uuid');
      return false;
    }

    // Construir las columnas de SET para el ON CONFLICT DO UPDATE
    // Excluimos explícitamente sincronizado, uuid_sync y la PK para evitar error 42601
    final setClauses = config.updateColumns
        .where((col) => col != 'uuid_sync' && col != config.idColumn && col != 'sincronizado')
        .map((col) => '$col = EXCLUDED.$col')
        .toList();
    // Dejar una única asignación explícita sincronizado = TRUE
    setClauses.add('sincronizado = TRUE');

    // Construir los nombres de columnas y placeholders
    // No incluimos el id local del remoto (podría no coincidir)
    map.remove(config.idColumn);
    map['sincronizado'] = true; // Marcar como sincronizado al bajar

    // Si la tabla tiene llave única natural (ej. nombre_departamento),
    // adoptar primero el uuid_sync de Supabase en el registro local
    // coincidente para que ON CONFLICT (uuid_sync) lo actualice sin error.
    final uniqueCol = config.uniqueColumn;
    if (uniqueCol != null && map[uniqueCol] != null) {
      await _db.query(
        '''
        UPDATE ${config.table}
        SET uuid_sync = @uuid_sync::uuid
        WHERE $uniqueCol = @unique_val
          AND uuid_sync <> @uuid_sync::uuid
        ''',
        params: {
          'uuid_sync': uuid,
          'unique_val': map[uniqueCol],
        },
      );
    }

    final columns = map.keys.toList();
    final placeholders = columns.map((c) => '@$c').toList();

    final sql = '''
      INSERT INTO ${config.table} (${columns.join(', ')})
      VALUES (${placeholders.join(', ')})
      ON CONFLICT (uuid_sync) DO UPDATE SET
      ${setClauses.join(', ')}
    ''';

    // Convertir valores JSONB (como permisos_ventanas) a String para postgres
    final params = <String, dynamic>{};
    for (final col in columns) {
      var value = map[col];
      if (value is Map || value is List) {
        // postgres v3 acepta estos tipos directamente como JSONB
        params[col] = value;
      } else {
        params[col] = value;
      }
    }

    await _db.query(sql, params: params);
    return true;
  }

  /// Trae de Supabase el padre [uuid] de [tabla] que falta en local y lo
  /// guarda con [_aplicarFilaPull] (que a su vez trae sus propios padres).
  /// Así una fila cuyo padre nunca bajó no queda omitida para siempre.
  Future<bool> _traerPadreRemoto(String tabla, String uuid) async {
    final clave = '$tabla/$uuid';
    if (_padresEnCurso.contains(clave) || _padresEnCurso.length >= profundidadMaximaPadres) {
      return false;
    }
    final config = tablasPull.where((c) => c.table == tabla).firstOrNull;
    if (config == null) return false;
    _padresEnCurso.add(clave);
    try {
      final fila = await _db.supabase.from(tabla).select().eq('uuid_sync', uuid).maybeSingle();
      if (fila == null) return false;
      final ok = await _aplicarFilaPull(config, Map<String, dynamic>.from(fila));
      if (ok) dev.log('[SyncService] 📥 PULL: padre traído bajo demanda $tabla.uuid_sync = $uuid');
      return ok;
    } catch (e) {
      dev.log('[SyncService] ❌ No se pudo traer el padre $tabla.uuid_sync = $uuid: $e');
      return false;
    } finally {
      _padresEnCurso.remove(clave);
    }
  }

  // ---------------------------------------------------------------------------
  // Búsquedas de padres para traducir FK (H09)
  // ---------------------------------------------------------------------------

  Future<String?> _uuidLocal(String tabla, String idCol, Object id) async {
    final r = await _db.query(
      'SELECT uuid_sync FROM $tabla WHERE $idCol = @id LIMIT 1',
      params: {'id': id},
    );
    if (r.isEmpty) return null;
    return r.first.toColumnMap()['uuid_sync']?.toString();
  }

  Future<Object?> _idLocal(String tabla, String idCol, String uuid) async {
    final r = await _db.query(
      'SELECT $idCol FROM $tabla WHERE uuid_sync = @uuid LIMIT 1',
      params: {'uuid': uuid},
    );
    if (r.isEmpty) return null;
    return r.first.toColumnMap()[idCol];
  }

  Future<String?> _uuidRemoto(String tabla, String idCol, Object id) async {
    final r = await _db.supabase
        .from(tabla)
        .select('uuid_sync')
        .eq(idCol, id)
        .limit(1)
        .maybeSingle();
    return r?['uuid_sync']?.toString();
  }

  Future<Object?> _idRemoto(String tabla, String idCol, String uuid) async {
    final r = await _db.supabase
        .from(tabla)
        .select(idCol)
        .eq('uuid_sync', uuid)
        .limit(1)
        .maybeSingle();
    return r?[idCol];
  }
}

// =============================================================================
// Modelos auxiliares internos
// =============================================================================

/// Configuración para hacer PULL de una tabla.
class PullConfig {
  final String table;
  final String idColumn;
  final List<String> updateColumns;
  final String? timestampColumn;

  const PullConfig(
    this.table,
    this.idColumn,
    this.updateColumns, {
    this.timestampColumn = 'fecha_actualizacion',
  });

  /// FKs a traducir de ids de Supabase a ids locales (H09); las mismas del PUSH.
  Map<String, FkMapping> get fkMappings =>
      SyncService.fkPorTabla[table] ?? const <String, FkMapping>{};

  /// Llave única natural de la tabla (si existe) para adoptar el `uuid_sync` remoto.
  String? get uniqueColumn => SyncService.llavesUnicasPorTabla[table];
}

/// Resultado de descargar una tabla.
class _ResultadoPullTabla {
  final bool ok;
  final DateTime? omitidaMasAntigua;
  const _ResultadoPullTabla(this.ok, [this.omitidaMasAntigua]);
}

