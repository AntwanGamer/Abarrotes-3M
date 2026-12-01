import 'dart:async';
import 'dart:developer' as dev;

import 'package:flutter/foundation.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:postgres/postgres.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Servicio centralizado de conexión a bases de datos.
///
/// Gestiona:
/// - Pool de conexiones a PostgreSQL local (paquete `postgres` v3).
/// - Cliente de Supabase para la nube.
/// - Acceso al `terminalId` configurado en `.env`.
class DatabaseService {
  static DatabaseService? _instance;

  Pool? _localPool;
  SupabaseClient? _supabaseClient;
  late final String terminalId;

  bool _initialized = false;

  /// Bandera global que indica si la app opera exclusivamente contra Supabase
  /// sin requerir base de datos PostgreSQL local instalada o activa.
  ///
  /// Se decide sólo en [init] y **no cambia durante la sesión**: los
  /// repositorios la leen en cada llamada y cambiarla a mitad de una
  /// operación es riesgoso (H12).
  bool isCloudOnlyMode = true;

  /// Datos de conexión a PostgreSQL local (para volver a probarla en Modo Solo Nube).
  Endpoint? _endpointLocal;

  /// Pasa a `true` cuando, estando en Modo Solo Nube, PostgreSQL local vuelve a
  /// responder. La app no cambia de modo: la pantalla pide reiniciar el programa (H12).
  final ValueNotifier<bool> localDisponibleDeNuevo = ValueNotifier<bool>(false);

  Timer? _vigilanteLocal;
  bool _probandoLocal = false;
  Future<bool> Function()? _probarLocal;

  /// Intervalo con el que se vuelve a probar PostgreSQL local en Modo Solo Nube.
  static const Duration intervaloVigilanciaLocal = Duration(seconds: 60);

  /// Límite de cada prueba de conexión local (el mismo que en [init]).
  static const Duration limiteConexionLocal = Duration(milliseconds: 1500);

  DatabaseService._();

  /// Singleton global.
  static DatabaseService get instance {
    _instance ??= DatabaseService._();
    return _instance!;
  }

  /// Indica si ya se completó la inicialización.
  bool get isInitialized => _initialized;

  /// Pool de conexiones a PostgreSQL local (API v3).
  Pool get localPool {
    if (_localPool == null) {
      throw StateError('PostgreSQL local no está disponible. Operando en Modo Solo Nube.');
    }
    return _localPool!;
  }

  /// Indica si Supabase fue configurado con credenciales válidas.
  bool get isSupabaseConfigured => _supabaseClient != null;

  /// Cliente de Supabase.
  SupabaseClient get supabase {
    if (_supabaseClient == null) {
      throw StateError('Supabase no ha sido inicializado. Verifica las credenciales en .env');
    }
    return _supabaseClient!;
  }

  // ---------------------------------------------------------------------------
  // Inicialización
  // ---------------------------------------------------------------------------

  /// Inicializa conexiones.
  /// Si PostgreSQL local no responde en 1.5 segundos o falla, activa automáticamente
  /// [isCloudOnlyMode = true] y continúa sin bloquear el arranque hacia el Login.
  Future<void> init() async {
    if (_initialized) return;

    // 1. Leer variables de entorno
    final host = dotenv.env['LOCAL_DB_HOST'] ?? 'localhost';
    final port = int.tryParse(dotenv.env['LOCAL_DB_PORT'] ?? '5432') ?? 5432;
    final dbName = dotenv.env['LOCAL_DB_NAME'] ?? 'abarrotes3m';
    final user = dotenv.env['LOCAL_DB_USER'] ?? 'postgres';
    final password = dotenv.env['LOCAL_DB_PASSWORD'] ?? '';

    final supabaseUrl = dotenv.env['SUPABASE_URL'] ?? '';
    final supabaseAnonKey = dotenv.env['SUPABASE_ANON_KEY'] ?? '';

    terminalId = dotenv.env['TERMINAL_ID'] ?? 'CAJA_01';

    // 2. Inicializar Supabase de forma prioritaria
    if (supabaseUrl.isNotEmpty && !supabaseUrl.contains('tu-proyecto')) {
      try {
        await Supabase.initialize(
          url: supabaseUrl,
          anonKey: supabaseAnonKey,
        );
        _supabaseClient = Supabase.instance.client;
        dev.log('[DatabaseService] ✅ Supabase inicializado correctamente ($supabaseUrl)');
      } catch (e) {
        dev.log('[DatabaseService] ⚠️ Supabase no disponible en arranque: $e');
      }
    } else {
      dev.log('[DatabaseService] ℹ️ Supabase no configurado en .env');
    }

    // 3. Probar conexión a PostgreSQL local con timeout estricto de 1.5 segundos
    try {
      final pool = Pool.withEndpoints(
        [
          Endpoint(
            host: host,
            port: port,
            database: dbName,
            username: user,
            password: password,
          ),
        ],
        settings: PoolSettings(
          maxConnectionCount: 5,
          sslMode: SslMode.disable,
        ),
      );

      await pool.execute(Sql.named('SELECT 1')).timeout(const Duration(milliseconds: 1500));
      _localPool = pool;
      isCloudOnlyMode = false;
      dev.log('[DatabaseService] ✅ PostgreSQL local conectado ($host:$port/$dbName)');
      await asegurarDatosPorDefecto();
    } catch (e) {
      _localPool = null;
      isCloudOnlyMode = true;
      dev.log('[DatabaseService] ☁️ PostgreSQL local no disponible tras timeout de 1.5s: $e. Activando Modo Solo Nube.');
      _endpointLocal = Endpoint(
        host: host,
        port: port,
        database: dbName,
        username: user,
        password: password,
      );
      iniciarVigilanciaLocal();
    }

    _initialized = true;
  }

  // ---------------------------------------------------------------------------
  // Vigilancia de PostgreSQL local en Modo Solo Nube (H12)
  // ---------------------------------------------------------------------------

  /// Empieza a probar PostgreSQL local cada [intervalo] mientras la app esté en
  /// Modo Solo Nube. [probar] permite sustituir la prueba real en pruebas.
  void iniciarVigilanciaLocal({
    Duration intervalo = intervaloVigilanciaLocal,
    Future<bool> Function()? probar,
  }) {
    detenerVigilanciaLocal();
    _probarLocal = probar ?? _probarConexionLocal;
    _vigilanteLocal = Timer.periodic(intervalo, (_) => verificarLocalAhora());
    dev.log('[DatabaseService] 👀 Vigilando PostgreSQL local cada ${intervalo.inSeconds} s.');
  }

  /// Detiene la vigilancia de PostgreSQL local.
  void detenerVigilanciaLocal() {
    _vigilanteLocal?.cancel();
    _vigilanteLocal = null;
  }

  /// Indica si la vigilancia sigue activa.
  bool get vigilandoLocal => _vigilanteLocal != null;

  /// Ejecuta una prueba de conexión local. Si responde, avisa con
  /// [localDisponibleDeNuevo] y detiene la vigilancia.
  Future<void> verificarLocalAhora() async {
    final probar = _probarLocal;
    if (probar == null || _probandoLocal || localDisponibleDeNuevo.value) return;
    _probandoLocal = true;
    try {
      if (await probar()) {
        dev.log('[DatabaseService] ✅ PostgreSQL local responde de nuevo; se pedirá reiniciar.');
        detenerVigilanciaLocal();
        localDisponibleDeNuevo.value = true;
      }
    } catch (_) {
      // Sigue sin responder; se reintenta en el siguiente intervalo.
    } finally {
      _probandoLocal = false;
    }
  }

  /// `SELECT 1` contra PostgreSQL local con una conexión aparte, sin tocar el
  /// pool en uso, con el mismo límite de 1.5 s del arranque.
  Future<bool> _probarConexionLocal() async {
    final endpoint = _endpointLocal;
    if (endpoint == null) return false;
    Connection? conn;
    try {
      conn = await Connection.open(
        endpoint,
        settings: const ConnectionSettings(
          sslMode: SslMode.disable,
          connectTimeout: limiteConexionLocal,
        ),
      ).timeout(limiteConexionLocal);
      await conn.execute('SELECT 1').timeout(limiteConexionLocal);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        await conn?.close();
      } catch (_) {}
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers de ejecución local
  // ---------------------------------------------------------------------------

  /// Ejecuta una consulta SQL con parámetros nombrados en PostgreSQL local.
  /// Retorna una [Result] iterable de filas.
  Future<Result> query(String sql, {Map<String, dynamic>? params}) async {
    if (_localPool == null) {
      throw StateError('PostgreSQL local no está conectado. Operando en Modo Solo Nube.');
    }
    return _localPool!.execute(
      Sql.named(sql),
      parameters: params ?? {},
    );
  }

  /// Ejecuta una transacción ACID en PostgreSQL local.
  Future<T> transaction<T>(
    Future<T> Function(TxSession session) action,
  ) async {
    if (_localPool == null) {
      throw StateError('PostgreSQL local no está conectado. Operando en Modo Solo Nube.');
    }
    return _localPool!.runTx(action);
  }

  // ---------------------------------------------------------------------------
  // Helpers de Supabase
  // ---------------------------------------------------------------------------

  /// Verifica si Supabase es alcanzable haciendo una consulta ligera.
  /// Retorna `true` si hay conexión real a la nube.
  Future<bool> isSupabaseReachable() async {
    if (_supabaseClient == null) return false;
    try {
      // Consulta ultra-ligera: solo verifica que Supabase responda.
      await _supabaseClient!
          .from('tbl_departamentos')
          .select('id_departamento')
          .limit(1);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Seed seguro de catálogos por defecto (sin colisiones de uuid_sync)
  // ---------------------------------------------------------------------------

  /// Asegura los registros mínimos en PostgreSQL local (`Sin Departamento`,
  /// formas de pago básicas, configuración y usuario administrador si está
  /// vacío). Si Supabase responde, adopta sus `uuid_sync` para evitar choques.
  Future<void> asegurarDatosPorDefecto() async {
    if (_localPool == null) return;
    try {
      final supabaseOk = await isSupabaseReachable();

      // 1. Departamento por defecto: Sin Departamento
      await _seedCatalogoConLlaveUnica(
        table: 'tbl_departamentos',
        uniqueCol: 'nombre_departamento',
        uniqueVal: 'Sin Departamento',
        supabaseOk: supabaseOk,
        insertLocalConUuid: (uuid, sincronizado) => query(
          '''
          INSERT INTO tbl_departamentos
            (nombre_departamento, estatus, uuid_sync, sincronizado, terminal_origen)
          VALUES
            ('Sin Departamento', 'Activo'::estatus_registro,
             COALESCE(@uuid::uuid, gen_random_uuid()), @sincronizado, @terminal)
          ON CONFLICT (nombre_departamento) DO UPDATE SET
            uuid_sync = COALESCE(@uuid::uuid, tbl_departamentos.uuid_sync),
            sincronizado = CASE WHEN @uuid IS NOT NULL THEN TRUE ELSE tbl_departamentos.sincronizado END
          ''',
          params: {
            'uuid': uuid,
            'sincronizado': sincronizado,
            'terminal': terminalId,
          },
        ),
      );

      // 2. Formas de pago por defecto
      for (final forma in const ['Efectivo', 'Tarjeta', 'Transferencia']) {
        await _seedCatalogoConLlaveUnica(
          table: 'tbl_formas_pago',
          uniqueCol: 'nombre_forma_pago',
          uniqueVal: forma,
          supabaseOk: supabaseOk,
          insertLocalConUuid: (uuid, sincronizado) => query(
            '''
            INSERT INTO tbl_formas_pago
              (nombre_forma_pago, estatus, uuid_sync, sincronizado, terminal_origen)
            VALUES
              (@nombre, 'Activo'::estatus_registro,
               COALESCE(@uuid::uuid, gen_random_uuid()), @sincronizado, @terminal)
            ON CONFLICT (nombre_forma_pago) DO UPDATE SET
              uuid_sync = COALESCE(@uuid::uuid, tbl_formas_pago.uuid_sync),
              sincronizado = CASE WHEN @uuid IS NOT NULL THEN TRUE ELSE tbl_formas_pago.sincronizado END
            ''',
            params: {
              'nombre': forma,
              'uuid': uuid,
              'sincronizado': sincronizado,
              'terminal': terminalId,
            },
          ),
        );
      }

      // 3. Configuración inicial (solo si local está vacío y nube tampoco tiene)
      final cfgLocal = await query('SELECT COUNT(*) AS c FROM tbl_configuracion');
      final cfgCount = int.tryParse(cfgLocal.first.toColumnMap()['c'].toString()) ?? 0;
      if (cfgCount == 0) {
        final tieneEnNube = supabaseOk &&
            (await _supabaseClient!.from('tbl_configuracion').select('id_configuracion').limit(1)).isNotEmpty;
        if (!tieneEnNube) {
          await query(
            '''
            INSERT INTO tbl_configuracion
              (nombre_negocio, mensaje_ticket, sincronizado, terminal_origen)
            VALUES
              ('Abarrotes 3M', '¡Gracias por su compra!', FALSE, @terminal)
            ''',
            params: {'terminal': terminalId},
          );
        }
      }

      // 4. Usuario administrador inicial (solo si local está vacío y nube tampoco tiene)
      final usrLocal = await query('SELECT COUNT(*) AS c FROM tbl_usuarios');
      final usrCount = int.tryParse(usrLocal.first.toColumnMap()['c'].toString()) ?? 0;
      if (usrCount == 0) {
        final tieneEnNube = supabaseOk &&
            (await _supabaseClient!.from('tbl_usuarios').select('id_usuario').limit(1)).isNotEmpty;
        if (!tieneEnNube) {
          final hash = BCrypt.hashpw('admin', BCrypt.gensalt());
          await query(
            '''
            INSERT INTO tbl_usuarios
              (nombre_completo, nombre_usuario, hash_password, permisos_ventanas,
               estatus, sincronizado, terminal_origen)
            VALUES
              ('Administrador General', 'admin', @hash, @permisos::jsonb,
               'Activo'::estatus_registro, FALSE, @terminal)
            ON CONFLICT (nombre_usuario) DO NOTHING
            ''',
            params: {
              'hash': hash,
              'permisos': '{"ventas":true,"clientes":true,"productos":true,"inventario":true,"corte":true,"reportes":true,"configuracion":true,"usuarios_gestionar":true,"movimientos_caja":true}',
              'terminal': terminalId,
            },
          );
        }
      }
    } catch (e) {
      dev.log('[DatabaseService] ⚠️ Error en seed por defecto (no bloqueante): $e');
    }
  }

  Future<void> _seedCatalogoConLlaveUnica({
    required String table,
    required String uniqueCol,
    required String uniqueVal,
    required bool supabaseOk,
    required Future<void> Function(String? uuidRemoto, bool sincronizado) insertLocalConUuid,
  }) async {
    String? uuidRemoto;
    if (supabaseOk && _supabaseClient != null) {
      try {
        final row = await _supabaseClient!
            .from(table)
            .select('uuid_sync')
            .eq(uniqueCol, uniqueVal)
            .maybeSingle();
        uuidRemoto = row?['uuid_sync']?.toString();
      } catch (_) {}
    }
    await insertLocalConUuid(uuidRemoto, uuidRemoto != null);
  }

  // ---------------------------------------------------------------------------
  // Limpieza
  // ---------------------------------------------------------------------------

  /// Cierra las conexiones. Llamar al cerrar la app si es necesario.
  Future<void> dispose() async {
    await _localPool?.close();
    dev.log('[DatabaseService] Pool local cerrado.');
  }
}

