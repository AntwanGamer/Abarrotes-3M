import 'dart:developer' as dev;
import 'package:postgres/postgres.dart';
import '../models/departamento.dart';
import '../models/forma_pago.dart';
import '../models/configuracion.dart';
import '../models/helpers.dart';
import '../models/promocion.dart';
import '../services/database_service.dart';

class ProductoDepartamentoResumen {
  final String codigoBarras;
  final String descripcion;

  const ProductoDepartamentoResumen({
    required this.codigoBarras,
    required this.descripcion,
  });

  factory ProductoDepartamentoResumen.fromMap(Map<String, dynamic> map) {
    return ProductoDepartamentoResumen(
      codigoBarras: parsePgString(map['codigo_barras']),
      descripcion: parsePgString(map['descripcion']),
    );
  }
}

/// Promoción extendida con información legible del producto asociado.
class PromocionConProducto {
  final Promocion promocion;
  final String codigoBarras;
  final String descripcionProducto;

  const PromocionConProducto({
    required this.promocion,
    required this.codigoBarras,
    required this.descripcionProducto,
  });
}

/// Repositorio local-first para catálogos: [tbl_departamentos], [tbl_formas_pago],
/// [tbl_promociones] y [tbl_configuracion].
class CatalogosRepository {
  final DatabaseService _db;

  CatalogosRepository(this._db);

  static CatalogosRepository? _instance;
  static CatalogosRepository get instance {
    _instance ??= CatalogosRepository(DatabaseService.instance);
    return _instance!;
  }

  // ---------------------------------------------------------------------------
  // Departamentos
  // ---------------------------------------------------------------------------

  /// Obtiene departamentos activos.
  Future<List<Departamento>> obtenerDepartamentos() async {
    await _obtenerOCrearIdSinDepartamento();

    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_departamentos')
          .select()
          .eq('estatus', 'Activo')
          .order('nombre_departamento', ascending: true);
      return (res as List).map((r) => Departamento.fromMap(r as Map<String, dynamic>)).toList();
    }

    final res = await _db.query(
      "SELECT * FROM tbl_departamentos WHERE estatus::text = 'Activo' ORDER BY nombre_departamento ASC",
    );
    return res.map((r) => Departamento.fromMap(r.toColumnMap())).toList();
  }

  /// Departamentos dados de baja (estatus 'Inactivo'), para la pestaña Restaurar.
  Future<List<Departamento>> obtenerDepartamentosInactivos() async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_departamentos')
          .select()
          .eq('estatus', 'Inactivo')
          .order('nombre_departamento', ascending: true);
      return (res as List).map((r) => Departamento.fromMap(r as Map<String, dynamic>)).toList();
    }

    final res = await _db.query(
      "SELECT * FROM tbl_departamentos WHERE estatus::text = 'Inactivo' ORDER BY nombre_departamento ASC",
    );
    return res.map((r) => Departamento.fromMap(r.toColumnMap())).toList();
  }

  /// Restaura un departamento dado de baja (estatus 'Activo'). Sus productos
  /// anteriores no regresan: al darlo de baja se pasaron a "Sin Departamento".
  Future<void> restaurarDepartamento(int idDepartamento) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      await _db.supabase.from('tbl_departamentos').update({
        'estatus': 'Activo',
        'fecha_actualizacion': now,
        'terminal_origen': _db.terminalId,
      }).eq('id_departamento', idDepartamento);
      return;
    }

    await _db.query(
      '''UPDATE tbl_departamentos SET
         estatus = 'Activo',
         fecha_actualizacion = @now,
         sincronizado = FALSE,
         terminal_origen = @terminal
         WHERE id_departamento = @id''',
      params: {'now': now, 'terminal': _db.terminalId, 'id': idDepartamento},
    );
  }

  /// Obtiene todos los productos asignados al departamento, incluidos los inactivos.
  Future<List<ProductoDepartamentoResumen>> obtenerProductosDeDepartamento(int idDepartamento) async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_productos')
          .select('codigo_barras, descripcion')
          .eq('id_departamento', idDepartamento)
          .order('descripcion', ascending: true);
      return (res as List)
          .map((r) => ProductoDepartamentoResumen.fromMap(r as Map<String, dynamic>))
          .toList();
    }

    final res = await _db.query(
      '''SELECT codigo_barras, descripcion FROM tbl_productos
         WHERE id_departamento = @id
         ORDER BY descripcion ASC''',
      params: {'id': idDepartamento},
    );
    return res.map((r) => ProductoDepartamentoResumen.fromMap(r.toColumnMap())).toList();
  }

  /// Crea un departamento nuevo.
  Future<Departamento> crearDepartamento(String nombre) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      final insertData = {
        'nombre_departamento': nombre.trim(),
        'estatus': 'Activo',
        'fecha_registro': now,
        'fecha_actualizacion': now,
        'sincronizado': true,
        'terminal_origen': _db.terminalId,
      };
      final res = await _db.supabase.from('tbl_departamentos').insert(insertData).select().single();
      dev.log('[CatalogosRepository] ✅ Departamento creado en Supabase: $nombre');
      return Departamento.fromMap(res);
    }

    final res = await _db.query(
      '''INSERT INTO tbl_departamentos
         (nombre_departamento, estatus, fecha_registro, fecha_actualizacion, sincronizado, terminal_origen)
         VALUES
         (@nombre, 'Activo', @now, @now, FALSE, @terminal)
         RETURNING *''',
      params: {
        'nombre': nombre.trim(),
        'now': now,
        'terminal': _db.terminalId,
      },
    );
    dev.log('[CatalogosRepository] ✅ Departamento creado: $nombre');
    return Departamento.fromMap(res.first.toColumnMap());
  }

  /// Actualiza el nombre de un departamento.
  Future<void> actualizarDepartamento(int idDepartamento, String nombre) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      await _db.supabase.from('tbl_departamentos').update({
        'nombre_departamento': nombre.trim(),
        'fecha_actualizacion': now,
      }).eq('id_departamento', idDepartamento);
      return;
    }

    await _db.query(
      '''UPDATE tbl_departamentos SET
         nombre_departamento = @nombre,
         fecha_actualizacion = @now,
         sincronizado = FALSE,
         terminal_origen = @terminal
         WHERE id_departamento = @id''',
      params: {
        'nombre': nombre.trim(),
        'now': now,
        'terminal': _db.terminalId,
        'id': idDepartamento,
      },
    );
  }

  /// Reasigna sus productos a "Sin Departamento" y da de baja el departamento.
  Future<int> eliminarDepartamento(int idDepartamento) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      final idSinDepartamento = await _obtenerOCrearIdSinDepartamento();
      if (idDepartamento == idSinDepartamento) {
        throw StateError('El departamento "Sin Departamento" no se puede eliminar.');
      }

      final productos = await _db.supabase
          .from('tbl_productos')
          .select('id_producto')
          .eq('id_departamento', idDepartamento);
      final cantidadProductos = (productos as List).length;
      if (cantidadProductos > 0) {
        await _db.supabase.from('tbl_productos').update({
          'id_departamento': idSinDepartamento,
          'fecha_actualizacion': now,
          'sincronizado': true,
          'terminal_origen': _db.terminalId,
        }).eq('id_departamento', idDepartamento);
      }
      await _db.supabase.from('tbl_departamentos').update({
        'estatus': 'Inactivo',
        'fecha_actualizacion': now,
      }).eq('id_departamento', idDepartamento);
      return cantidadProductos;
    }

    return _db.transaction((tx) async {
      final departamentoSinResult = await tx.execute(
        Sql.named('''SELECT id_departamento FROM tbl_departamentos
                     WHERE LOWER(TRIM(nombre_departamento)) = LOWER(@nombre)
                       AND estatus::text = 'Activo'
                     ORDER BY id_departamento LIMIT 1'''),
        parameters: {'nombre': 'Sin Departamento'},
      );
      final idSinDepartamento = departamentoSinResult.isNotEmpty
          ? parseIntSafe(departamentoSinResult.first.toColumnMap()['id_departamento'])
          : parseIntSafe((await tx.execute(
              Sql.named('''INSERT INTO tbl_departamentos
                           (nombre_departamento, estatus, fecha_registro, fecha_actualizacion,
                            sincronizado, terminal_origen)
                           VALUES (@nombre, 'Activo', @now, @now, FALSE, @terminal)
                           RETURNING id_departamento'''),
              parameters: {
                'nombre': 'Sin Departamento',
                'now': now,
                'terminal': _db.terminalId,
              },
            )).first.toColumnMap()['id_departamento']);

      if (idDepartamento == idSinDepartamento) {
        throw StateError('El departamento "Sin Departamento" no se puede eliminar.');
      }

      final productos = await tx.execute(
        Sql.named('SELECT COUNT(*) AS cantidad FROM tbl_productos WHERE id_departamento = @id'),
        parameters: {'id': idDepartamento},
      );
      final cantidadProductos = parseIntSafe(productos.first.toColumnMap()['cantidad']);
      if (cantidadProductos > 0) {
        await tx.execute(
          Sql.named('''UPDATE tbl_productos SET
                       id_departamento = @idSinDepartamento,
                       fecha_actualizacion = @now,
                       sincronizado = FALSE,
                       terminal_origen = @terminal
                       WHERE id_departamento = @id'''),
          parameters: {
            'idSinDepartamento': idSinDepartamento,
            'now': now,
            'terminal': _db.terminalId,
            'id': idDepartamento,
          },
        );
      }
      await tx.execute(
        Sql.named('''UPDATE tbl_departamentos SET
                     estatus = 'Inactivo',
                     fecha_actualizacion = @now,
                     sincronizado = FALSE,
                     terminal_origen = @terminal
                     WHERE id_departamento = @id'''),
        parameters: {
          'now': now,
          'terminal': _db.terminalId,
          'id': idDepartamento,
        },
      );
      return cantidadProductos;
    });
  }

  Future<int> _obtenerOCrearIdSinDepartamento() async {
    if (_db.isCloudOnlyMode) {
      final existente = await _db.supabase
          .from('tbl_departamentos')
          .select('id_departamento')
          .ilike('nombre_departamento', 'Sin Departamento')
          .eq('estatus', 'Activo')
          .order('id_departamento')
          .limit(1)
          .maybeSingle();
      if (existente != null) return parseIntSafe(existente['id_departamento']);

      final now = DateTime.now().toIso8601String();
      final nuevo = await _db.supabase.from('tbl_departamentos').insert({
        'nombre_departamento': 'Sin Departamento',
        'estatus': 'Activo',
        'fecha_registro': now,
        'fecha_actualizacion': now,
        'sincronizado': true,
        'terminal_origen': _db.terminalId,
      }).select('id_departamento').single();
      return parseIntSafe(nuevo['id_departamento']);
    }

    final existente = await _db.query(
      '''SELECT id_departamento FROM tbl_departamentos
         WHERE LOWER(TRIM(nombre_departamento)) = LOWER(@nombre)
           AND estatus::text = 'Activo'
         ORDER BY id_departamento LIMIT 1''',
      params: {'nombre': 'Sin Departamento'},
    );
    if (existente.isNotEmpty) {
      return parseIntSafe(existente.first.toColumnMap()['id_departamento']);
    }

    final now = DateTime.now().toIso8601String();
    final nuevo = await _db.query(
      '''INSERT INTO tbl_departamentos
         (nombre_departamento, estatus, fecha_registro, fecha_actualizacion, sincronizado, terminal_origen)
         VALUES ('Sin Departamento', 'Activo', @now, @now, FALSE, @terminal)
         RETURNING id_departamento''',
      params: {'now': now, 'terminal': _db.terminalId},
    );
    return parseIntSafe(nuevo.first.toColumnMap()['id_departamento']);
  }

  // ---------------------------------------------------------------------------
  // Formas de Pago
  // ---------------------------------------------------------------------------

  /// Obtiene formas de pago activas (Efectivo, Tarjeta, Transferencia, Crédito, Vales).
  Future<List<FormaPago>> obtenerFormasPago() async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_formas_pago')
          .select()
          .eq('estatus', 'Activo')
          .order('id_forma_pago', ascending: true);
      return (res as List).map((r) => FormaPago.fromMap(r as Map<String, dynamic>)).toList();
    }

    final res = await _db.query(
      "SELECT * FROM tbl_formas_pago WHERE estatus::text = 'Activo' ORDER BY id_forma_pago",
    );
    return res.map((r) => FormaPago.fromMap(r.toColumnMap())).toList();
  }

  /// Busca una forma de pago por nombre (case-insensitive) y retorna su id_forma_pago.
  Future<int?> obtenerIdFormaPagoPorNombre(String nombre) async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_formas_pago')
          .select('id_forma_pago')
          .ilike('nombre_forma_pago', nombre.trim())
          .eq('estatus', 'Activo')
          .limit(1)
          .maybeSingle();
      if (res == null) return null;
      return res['id_forma_pago'] as int?;
    }

    final res = await _db.query(
      "SELECT id_forma_pago FROM tbl_formas_pago WHERE LOWER(nombre_forma_pago) = @nombre AND estatus::text = 'Activo' LIMIT 1",
      params: {'nombre': nombre.trim().toLowerCase()},
    );
    if (res.isEmpty) return null;
    return res.first.toColumnMap()['id_forma_pago'] as int?;
  }

  // ---------------------------------------------------------------------------
  // Promociones
  // ---------------------------------------------------------------------------

  /// Obtiene todas las promociones activas junto con la información de su producto.
  Future<List<PromocionConProducto>> obtenerTodasPromociones() async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase
          .from('tbl_promociones')
          .select('*, tbl_productos(codigo_barras, descripcion)')
          .eq('estatus', 'Activo')
          .order('fecha_inicio', ascending: false);

      return (res as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        final prod = m['tbl_productos'];
        final cod = (prod is Map ? prod['codigo_barras'] : null)?.toString() ?? '';
        final desc = (prod is Map ? prod['descripcion'] : null)?.toString() ?? '';
        return PromocionConProducto(
          promocion: Promocion.fromMap(m),
          codigoBarras: cod,
          descripcionProducto: desc,
        );
      }).toList();
    }

    const sql = '''
      SELECT pr.*, p.codigo_barras, p.descripcion
      FROM tbl_promociones pr
      JOIN tbl_productos p ON pr.id_producto = p.id_producto
      WHERE pr.estatus::text = 'Activo'
      ORDER BY pr.fecha_inicio DESC
    ''';
    final res = await _db.query(sql);
    return res.map((r) {
      final m = r.toColumnMap();
      return PromocionConProducto(
        promocion: Promocion.fromMap(m),
        codigoBarras: parsePgString(m['codigo_barras']),
        descripcionProducto: parsePgString(m['descripcion']),
      );
    }).toList();
  }

  /// Crea una nueva promoción.
  Future<Promocion> crearPromocion({
    required String nombrePromocion,
    required int idProducto,
    required String tipoPromocion, // 'Porcentaje' | 'Monto' | 'Multiple'
    required double cantidadMinima,
    double? cantidadPaga,
    required double valorDescuento,
    required DateTime fechaInicio,
    required DateTime fechaFin,
  }) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      final insertData = {
        'nombre_promocion': nombrePromocion.trim(),
        'id_producto': idProducto,
        'tipo_promocion': tipoPromocion,
        'cantidad_minima': cantidadMinima,
        'cantidad_paga': cantidadPaga,
        'valor_descuento': valorDescuento,
        'fecha_inicio': fechaInicio.toIso8601String(),
        'fecha_fin': fechaFin.toIso8601String(),
        'estatus': 'Activo',
        'fecha_registro': now,
        'fecha_actualizacion': now,
        'sincronizado': true,
        'terminal_origen': _db.terminalId,
      };
      final res = await _db.supabase.from('tbl_promociones').insert(insertData).select().single();
      dev.log('[CatalogosRepository] ✅ Promoción creada en Supabase: $nombrePromocion');
      return Promocion.fromMap(res);
    }

    final res = await _db.query(
      '''INSERT INTO tbl_promociones
         (nombre_promocion, id_producto, tipo_promocion, cantidad_minima,
          cantidad_paga, valor_descuento, fecha_inicio, fecha_fin,
          estatus, fecha_registro, fecha_actualizacion, sincronizado, terminal_origen)
         VALUES
         (@nombre, @idProd, @tipo, @cantMin,
          @cantPaga, @valorDesc, @fIni, @fFin,
          'Activo', @now, @now, FALSE, @terminal)
         RETURNING *''',
      params: {
        'nombre': nombrePromocion.trim(),
        'idProd': idProducto,
        'tipo': tipoPromocion,
        'cantMin': cantidadMinima,
        'cantPaga': cantidadPaga,
        'valorDesc': valorDescuento,
        'fIni': fechaInicio.toIso8601String(),
        'fFin': fechaFin.toIso8601String(),
        'now': now,
        'terminal': _db.terminalId,
      },
    );
    dev.log('[CatalogosRepository] ✅ Promoción creada: $nombrePromocion');
    return Promocion.fromMap(res.first.toColumnMap());
  }

  /// Actualiza una promoción existente.
  Future<void> actualizarPromocion({
    required int idPromocion,
    required String nombrePromocion,
    required int idProducto,
    required String tipoPromocion,
    required double cantidadMinima,
    double? cantidadPaga,
    required double valorDescuento,
    required DateTime fechaInicio,
    required DateTime fechaFin,
  }) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      await _db.supabase.from('tbl_promociones').update({
        'nombre_promocion': nombrePromocion.trim(),
        'id_producto': idProducto,
        'tipo_promocion': tipoPromocion,
        'cantidad_minima': cantidadMinima,
        'cantidad_paga': cantidadPaga,
        'valor_descuento': valorDescuento,
        'fecha_inicio': fechaInicio.toIso8601String(),
        'fecha_fin': fechaFin.toIso8601String(),
        'fecha_actualizacion': now,
      }).eq('id_promocion', idPromocion);
      return;
    }

    await _db.query(
      '''UPDATE tbl_promociones SET
         nombre_promocion = @nombre,
         id_producto = @idProd,
         tipo_promocion = @tipo,
         cantidad_minima = @cantMin,
         cantidad_paga = @cantPaga,
         valor_descuento = @valorDesc,
         fecha_inicio = @fIni,
         fecha_fin = @fFin,
         fecha_actualizacion = @now,
         sincronizado = FALSE,
         terminal_origen = @terminal
         WHERE id_promocion = @id''',
      params: {
        'nombre': nombrePromocion.trim(),
        'idProd': idProducto,
        'tipo': tipoPromocion,
        'cantMin': cantidadMinima,
        'cantPaga': cantidadPaga,
        'valorDesc': valorDescuento,
        'fIni': fechaInicio.toIso8601String(),
        'fFin': fechaFin.toIso8601String(),
        'now': now,
        'terminal': _db.terminalId,
        'id': idPromocion,
      },
    );
  }

  /// Desactiva una promoción (baja lógica).
  Future<void> desactivarPromocion(int idPromocion) async {
    final now = DateTime.now().toIso8601String();

    if (_db.isCloudOnlyMode) {
      await _db.supabase.from('tbl_promociones').update({
        'estatus': 'Inactivo',
        'fecha_actualizacion': now,
      }).eq('id_promocion', idPromocion);
      return;
    }

    await _db.query(
      '''UPDATE tbl_promociones SET
         estatus = 'Inactivo',
         fecha_actualizacion = @now,
         sincronizado = FALSE,
         terminal_origen = @terminal
         WHERE id_promocion = @id''',
      params: {
        'now': now,
        'terminal': _db.terminalId,
        'id': idPromocion,
      },
    );
  }

  /// Obtiene promociones activas y vigentes para un producto.
  Future<List<Promocion>> obtenerPromocionesVigentes(int idProducto) async {
    if (_db.isCloudOnlyMode) {
      final nowStr = DateTime.now().toIso8601String().substring(0, 10);
      final res = await _db.supabase
          .from('tbl_promociones')
          .select()
          .eq('id_producto', idProducto)
          .eq('estatus', 'Activo')
          .lte('fecha_inicio', nowStr)
          .or('fecha_fin.is.null,fecha_fin.gte.$nowStr');
      return (res as List).map((r) => Promocion.fromMap(r as Map<String, dynamic>)).toList();
    }

    final res = await _db.query(
      '''SELECT * FROM tbl_promociones
         WHERE id_producto = @idProd
           AND estatus::text = 'Activo'
           AND CURRENT_DATE >= fecha_inicio
           AND (fecha_fin IS NULL OR CURRENT_DATE <= fecha_fin)''',
      params: {'idProd': idProducto},
    );
    return res.map((r) => Promocion.fromMap(r.toColumnMap())).toList();
  }

  /// Obtiene las promociones activas y vigentes agrupadas por `id_producto`.
  Future<Map<int, List<Promocion>>> obtenerPromocionesVigentesPorProductos(
    List<int> idsProducto,
  ) async {
    final unicos = idsProducto.where((id) => id > 0).toSet().toList();
    if (unicos.isEmpty) return {};

    final mapa = <int, List<Promocion>>{
      for (final id in unicos) id: <Promocion>[],
    };

    if (_db.isCloudOnlyMode) {
      final nowStr = DateTime.now().toIso8601String().substring(0, 10);
      final res = await _db.supabase
          .from('tbl_promociones')
          .select()
          .inFilter('id_producto', unicos)
          .eq('estatus', 'Activo')
          .lte('fecha_inicio', nowStr)
          .or('fecha_fin.is.null,fecha_fin.gte.$nowStr');
      for (final r in (res as List)) {
        final promo = Promocion.fromMap(Map<String, dynamic>.from(r as Map));
        mapa.putIfAbsent(promo.idProducto, () => []).add(promo);
      }
      return mapa;
    }

    final placeholders = List.generate(unicos.length, (i) => '@id$i').join(', ');
    final params = {for (var i = 0; i < unicos.length; i++) 'id$i': unicos[i]};
    final res = await _db.query(
      '''SELECT * FROM tbl_promociones
         WHERE id_producto IN ($placeholders)
           AND estatus::text = 'Activo'
           AND CURRENT_DATE >= fecha_inicio
           AND (fecha_fin IS NULL OR CURRENT_DATE <= fecha_fin)''',
      params: params,
    );
    for (final r in res) {
      final promo = Promocion.fromMap(r.toColumnMap());
      mapa.putIfAbsent(promo.idProducto, () => []).add(promo);
    }
    return mapa;
  }

  /// Obtiene la configuración del negocio.
  Future<ConfiguracionNegocio?> obtenerConfiguracion() async {
    if (_db.isCloudOnlyMode) {
      final res = await _db.supabase.from('tbl_configuracion').select().limit(1).maybeSingle();
      if (res == null) return null;
      return ConfiguracionNegocio.fromMap(res);
    }

    final res = await _db.query('SELECT * FROM tbl_configuracion LIMIT 1');
    if (res.isEmpty) return null;
    return ConfiguracionNegocio.fromMap(res.first.toColumnMap());
  }

  /// Guarda o actualiza la configuración del negocio y ticket.
  Future<void> guardarConfiguracion({
    required String nombreNegocio,
    String? direccionNegocio,
    String? telefonoNegocio,
    String? rfcNegocio,
    String? encabezadoExtra,
    String? mensajeTicket,
    String? pieTicketExtra,
    String? logoBase64,
    int lineasSuperior = 2,
    int lineasInferior = 5,
    bool incluirPrecioUnitario = true,
    bool descripcionCompleta = false,
    bool imprimirDatosCliente = false,
    required bool imprimirTicket,
  }) async {
    final now = DateTime.now().toIso8601String();

    final payload = <String, dynamic>{
      'nombre_negocio': nombreNegocio.trim(),
      'direccion_negocio': direccionNegocio?.trim().isEmpty == true ? null : direccionNegocio?.trim(),
      'telefono_negocio': telefonoNegocio?.trim().isEmpty == true ? null : telefonoNegocio?.trim(),
      'rfc_negocio': rfcNegocio?.trim().isEmpty == true ? null : rfcNegocio?.trim(),
      'encabezado_extra': encabezadoExtra?.trim().isEmpty == true ? null : encabezadoExtra?.trim(),
      'mensaje_ticket': mensajeTicket?.trim().isEmpty == true ? null : mensajeTicket?.trim(),
      'pie_ticket_extra': pieTicketExtra?.trim().isEmpty == true ? null : pieTicketExtra?.trim(),
      'logo_base64': logoBase64?.trim().isEmpty == true ? null : logoBase64?.trim(),
      'lineas_superior': lineasSuperior,
      'lineas_inferior': lineasInferior,
      'incluir_precio_unitario': incluirPrecioUnitario,
      'descripcion_completa': descripcionCompleta,
      'imprimir_datos_cliente': imprimirDatosCliente,
      'imprimir_ticket': imprimirTicket,
      'fecha_actualizacion': now,
    };

    if (_db.isCloudOnlyMode) {
      final existe = await _db.supabase.from('tbl_configuracion').select('id_configuracion').limit(1).maybeSingle();
      if (existe == null) {
        payload['fecha_registro'] = now;
        payload['sincronizado'] = true;
        payload['terminal_origen'] = _db.terminalId;
        await _db.supabase.from('tbl_configuracion').insert(payload);
      } else {
        final id = existe['id_configuracion'];
        await _db.supabase.from('tbl_configuracion').update(payload).eq('id_configuracion', id);
      }
      return;
    }

    final existe = await _db.query('SELECT id_configuracion FROM tbl_configuracion LIMIT 1');
    if (existe.isEmpty) {
      await _db.query('''
        INSERT INTO tbl_configuracion
        (nombre_negocio, direccion_negocio, telefono_negocio, rfc_negocio, encabezado_extra,
         mensaje_ticket, pie_ticket_extra, logo_base64, lineas_superior, lineas_inferior,
         incluir_precio_unitario, descripcion_completa, imprimir_datos_cliente, imprimir_ticket,
         fecha_registro, fecha_actualizacion, sincronizado, terminal_origen)
        VALUES
        (@nombre, @dir, @tel, @rfc, @encExtra,
         @msj, @pieExtra, @logo, @linSup, @linInf,
         @incPu, @descComp, @impCli, @imp,
         @now, @now, FALSE, @term)
      ''', params: {
        'nombre': nombreNegocio.trim(),
        'dir': direccionNegocio?.trim().isEmpty == true ? null : direccionNegocio?.trim(),
        'tel': telefonoNegocio?.trim().isEmpty == true ? null : telefonoNegocio?.trim(),
        'rfc': rfcNegocio?.trim().isEmpty == true ? null : rfcNegocio?.trim(),
        'encExtra': encabezadoExtra?.trim().isEmpty == true ? null : encabezadoExtra?.trim(),
        'msj': mensajeTicket?.trim().isEmpty == true ? null : mensajeTicket?.trim(),
        'pieExtra': pieTicketExtra?.trim().isEmpty == true ? null : pieTicketExtra?.trim(),
        'logo': logoBase64?.trim().isEmpty == true ? null : logoBase64?.trim(),
        'linSup': lineasSuperior,
        'linInf': lineasInferior,
        'incPu': incluirPrecioUnitario,
        'descComp': descripcionCompleta,
        'impCli': imprimirDatosCliente,
        'imp': imprimirTicket,
        'now': now,
        'term': _db.terminalId,
      });
    } else {
      final id = existe.first.toColumnMap()['id_configuracion'];
      await _db.query('''
        UPDATE tbl_configuracion SET
          nombre_negocio = @nombre,
          direccion_negocio = @dir,
          telefono_negocio = @tel,
          rfc_negocio = @rfc,
          encabezado_extra = @encExtra,
          mensaje_ticket = @msj,
          pie_ticket_extra = @pieExtra,
          logo_base64 = @logo,
          lineas_superior = @linSup,
          lineas_inferior = @linInf,
          incluir_precio_unitario = @incPu,
          descripcion_completa = @descComp,
          imprimir_datos_cliente = @impCli,
          imprimir_ticket = @imp,
          fecha_actualizacion = @now,
          sincronizado = FALSE,
          terminal_origen = @term
        WHERE id_configuracion = @id
      ''', params: {
        'nombre': nombreNegocio.trim(),
        'dir': direccionNegocio?.trim().isEmpty == true ? null : direccionNegocio?.trim(),
        'tel': telefonoNegocio?.trim().isEmpty == true ? null : telefonoNegocio?.trim(),
        'rfc': rfcNegocio?.trim().isEmpty == true ? null : rfcNegocio?.trim(),
        'encExtra': encabezadoExtra?.trim().isEmpty == true ? null : encabezadoExtra?.trim(),
        'msj': mensajeTicket?.trim().isEmpty == true ? null : mensajeTicket?.trim(),
        'pieExtra': pieTicketExtra?.trim().isEmpty == true ? null : pieTicketExtra?.trim(),
        'logo': logoBase64?.trim().isEmpty == true ? null : logoBase64?.trim(),
        'linSup': lineasSuperior,
        'linInf': lineasInferior,
        'incPu': incluirPrecioUnitario,
        'descComp': descripcionCompleta,
        'impCli': imprimirDatosCliente,
        'imp': imprimirTicket,
        'now': now,
        'term': _db.terminalId,
        'id': id,
      });
    }
  }
}

/// Alias oficial para acceder a la configuración del negocio.
typedef ConfiguracionRepository = CatalogosRepository;
