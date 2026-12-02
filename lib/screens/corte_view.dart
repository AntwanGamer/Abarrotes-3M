import 'dart:developer' as dev;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_theme.dart';
import '../models/corte_caja.dart';
import '../models/movimiento_caja.dart';
import '../repositories/auth_repository.dart';
import '../repositories/cortes_caja_repository.dart';
import '../services/database_service.dart';
import '../services/sync_service.dart';
import '../models/helpers.dart';

// ─────────────────────────── MODELO LOCAL DE RESUMEN ────────────────────────

/// Totales calculados en tiempo real desde PostgreSQL para el corte activo.
class _ResumenCorte {
  final double ventasTotales;

  /// Efectivo neto (monto - cambio) de ventas **completadas**.
  final double ventasEfectivo;

  /// Efectivo de ventas del turno (o del día) que después se cancelaron.
  final double devolucionesEfectivo;

  /// Corte del día: suma del fondo inicial de los turnos abiertos hoy.
  /// (En el corte de cajero se usa el fondo del turno.)
  final double fondoCaja;
  final double abonosEfectivo;
  final double gananciaTotal;
  final int numeroVentas;
  final Map<String, double> ventasPorMetodo;
  final List<Map<String, dynamic>> ventasPorDepartamento;

  /// `{'nombre', 'ganancia'}` por departamento; su suma es [gananciaTotal].
  final List<Map<String, dynamic>> gananciaPorDepartamento;

  const _ResumenCorte({
    this.ventasTotales = 0,
    this.ventasEfectivo = 0,
    this.devolucionesEfectivo = 0,
    this.fondoCaja = 0,
    this.abonosEfectivo = 0,
    this.gananciaTotal = 0,
    this.numeroVentas = 0,
    this.ventasPorMetodo = const {},
    this.ventasPorDepartamento = const [],
    this.gananciaPorDepartamento = const [],
  });
}

/// Etiqueta de las ventas cuyo producto no tiene departamento.
const String etiquetaSinDepartamento = '- Sin Departamento -';

/// Dinero en Caja del corte de cajero (estilo eleventa):
/// fondo + ventas en efectivo + abonos + entradas − salidas − devoluciones.
/// [ventasEfectivo] es el efectivo de **todas** las ventas del turno, incluidas
/// las que luego se cancelaron; esas se restan en [devolucionesEfectivo].
double totalDineroEnCaja({
  required double fondo,
  required double ventasEfectivo,
  required double abonosEfectivo,
  required double entradas,
  required double salidas,
  required double devolucionesEfectivo,
}) =>
    fondo + ventasEfectivo + abonosEfectivo + entradas - salidas - devolucionesEfectivo;

/// Redondea a centavos.
double _centavos(double v) => double.parse(v.toStringAsFixed(2));

/// Ganancia total = suma de la ganancia (ya en centavos) de cada departamento,
/// para que el indicador "Ganancia" coincida exactamente con el desglose.
double sumaGananciaDepartamentos(List<Map<String, dynamic>> deptos) =>
    _centavos(deptos.fold(0.0, (a, d) => a + ((d['ganancia'] as num?)?.toDouble() ?? 0.0)));

// ─────────────────────────────── REPOSITORIO ──────────────────────────────

/// Consultas adicionales de resumen de corte (no incluidas en CortesCajaRepository).
class _CorteResumenDB {
  final DatabaseService _db;
  _CorteResumenDB(this._db);

  Future<_ResumenCorte> obtenerResumen({
    required int idCorte,
    bool esDia = false,
  }) async {
    if (_db.isCloudOnlyMode) {
      // 1. Ventas desde Supabase
      var vQuery = _db.supabase
          .from('tbl_ventas')
          .select('id_venta, total, fecha_venta, tbl_detalle_ventas(importe, cantidad, costo_unitario, id_producto, tbl_productos(tbl_departamentos(nombre_departamento)))')
          .eq('estatus_venta', 'Completada');

      if (esDia) {
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();
        vQuery = vQuery.gte('fecha_venta', todayStart);
      } else {
        vQuery = vQuery.eq('id_corte', idCorte);
      }

      final ventasRes = await vQuery;
      final ventasList = List<Map<String, dynamic>>.from(ventasRes);

      final numVentas = ventasList.length;
      double totalVentas = 0.0;
      final Map<String, double> deptosMap = {};
      final Map<String, double> gananciaMap = {};

      for (final v in ventasList) {
        totalVentas += parseDecimal(v['total']);
        final detalles = v['tbl_detalle_ventas'];
        if (detalles is List) {
          for (final d in detalles) {
            final imp = parseDecimal(d['importe']);
            final cant = parseDecimal(d['cantidad']);
            final costo = parseDecimal(d['costo_unitario']);

            String deptoNom = etiquetaSinDepartamento;
            final prod = d['tbl_productos'];
            if (prod is Map) {
              final dept = prod['tbl_departamentos'];
              if (dept is Map && dept['nombre_departamento'] != null) {
                deptoNom = dept['nombre_departamento'].toString();
              }
            }
            deptosMap[deptoNom] = (deptosMap[deptoNom] ?? 0.0) + imp;
            gananciaMap[deptoNom] = (gananciaMap[deptoNom] ?? 0.0) + (imp - (cant * costo));
          }
        }
      }

      // 2. Pagos y forma de pago
      final idsVentas = ventasList.map((v) => v['id_venta']).toList();
      final metodosMap = <String, double>{};
      double efVentas = 0.0;

      if (idsVentas.isNotEmpty) {
        final pagosRes = await _db.supabase
            .from('tbl_pagos_venta')
            .select('monto, cambio, tbl_formas_pago(nombre_forma_pago)')
            .inFilter('id_venta', idsVentas);

        for (final p in pagosRes) {
          final fp = p['tbl_formas_pago'];
          final fpNombre = (fp is Map ? fp['nombre_forma_pago'] : null)?.toString() ?? 'Efectivo';
          final monto = parseDecimal(p['monto']);
          final cambio = parseDecimal(p['cambio']);
          // Lo cobrado por forma de pago es monto - cambio (no lo recibido).
          metodosMap[fpNombre] = (metodosMap[fpNombre] ?? 0.0) + (monto - cambio);
          if (fpNombre.toLowerCase().contains('efectivo')) {
            efVentas += (monto - cambio);
          }
        }
      }

      // 2b. Devoluciones en efectivo (ventas del turno / del día canceladas)
      double devoluciones = 0.0;
      double fondoDia = 0.0;
      {
        var cQuery = _db.supabase
            .from('tbl_ventas')
            .select('id_venta')
            .eq('estatus_venta', 'Cancelada');
        if (esDia) {
          final now = DateTime.now();
          cQuery = cQuery.gte('fecha_venta', DateTime(now.year, now.month, now.day).toIso8601String());
        } else {
          cQuery = cQuery.eq('id_corte', idCorte);
        }
        final canceladas = await cQuery;
        final idsCanceladas = (canceladas as List).map((v) => v['id_venta']).toList();
        if (idsCanceladas.isNotEmpty) {
          final pagosCanc = await _db.supabase
              .from('tbl_pagos_venta')
              .select('monto, cambio, tbl_formas_pago(nombre_forma_pago)')
              .inFilter('id_venta', idsCanceladas);
          for (final p in pagosCanc) {
            final fp = p['tbl_formas_pago'];
            final fpNombre = (fp is Map ? fp['nombre_forma_pago'] : null)?.toString() ?? '';
            if (fpNombre.toLowerCase().contains('efectivo')) {
              devoluciones += (parseDecimal(p['monto']) - parseDecimal(p['cambio']));
            }
          }
        }
      }
      if (esDia) {
        final now = DateTime.now();
        final cortesHoy = await _db.supabase
            .from('tbl_cortes_caja')
            .select('fondo_inicial')
            .gte('fecha_apertura', DateTime(now.year, now.month, now.day).toIso8601String());
        for (final c in cortesHoy) {
          fondoDia += parseDecimal(c['fondo_inicial']);
        }
      }

      // 3. Abonos en efectivo
      var aQuery = _db.supabase
          .from('tbl_abonos_clientes')
          .select('monto, tbl_formas_pago(nombre_forma_pago)');
      if (esDia) {
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();
        aQuery = aQuery.gte('fecha_registro', todayStart);
      } else {
        aQuery = aQuery.eq('id_corte', idCorte);
      }

      final abonosRes = await aQuery;
      double efAbonos = 0.0;
      for (final a in abonosRes) {
        final fp = a['tbl_formas_pago'];
        final fpNombre = (fp is Map ? fp['nombre_forma_pago'] : null)?.toString() ?? 'Efectivo';
        if (fpNombre.toLowerCase().contains('efectivo')) {
          efAbonos += parseDecimal(a['monto']);
        }
      }

      final deptos = deptosMap.entries
          .map((e) => {'nombre': e.key, 'subtotal': e.value})
          .toList()
        ..sort((a, b) => (b['subtotal'] as double).compareTo(a['subtotal'] as double));
      final ganancias = gananciaMap.entries
          .map((e) => {'nombre': e.key, 'ganancia': _centavos(e.value)})
          .toList()
        ..sort((a, b) => (b['ganancia'] as double).compareTo(a['ganancia'] as double));

      return _ResumenCorte(
        ventasTotales: totalVentas,
        ventasEfectivo: efVentas,
        devolucionesEfectivo: devoluciones,
        fondoCaja: fondoDia,
        abonosEfectivo: efAbonos,
        gananciaTotal: sumaGananciaDepartamentos(ganancias),
        numeroVentas: numVentas,
        ventasPorMetodo: metodosMap,
        ventasPorDepartamento: deptos,
        gananciaPorDepartamento: ganancias,
      );
    }

    final whereCorte =
        esDia ? "DATE(v.fecha_venta) = CURRENT_DATE" : "v.id_corte = @idCorte";
    final params = esDia ? const <String, dynamic>{} : {'idCorte': idCorte};

    // 1. Número de ventas y total. Sin JOIN al detalle: con el JOIN cada venta
    //    se contaba y sumaba una vez por partida.
    final resVentas = await _db.query('''
      SELECT
        COUNT(*) AS num_ventas,
        COALESCE(SUM(v.total), 0) AS total_ventas
      FROM tbl_ventas v
      WHERE $whereCorte
        AND v.estatus_venta::text = 'Completada'
    ''', params: params);

    final rowV = resVentas.isNotEmpty ? resVentas.first.toColumnMap() : {};
    final totalVentas = parseDecimal(rowV['total_ventas']);
    final numVentas = parseIntSafe(rowV['num_ventas']);

    // 2. Ventas en efectivo
    final resEfectivo = await _db.query('''
      SELECT COALESCE(SUM(pv.monto - COALESCE(pv.cambio,0)), 0) AS efe
      FROM tbl_pagos_venta pv
      JOIN tbl_ventas v ON pv.id_venta = v.id_venta
      JOIN tbl_formas_pago fp ON pv.id_forma_pago = fp.id_forma_pago
      WHERE $whereCorte
        AND LOWER(fp.nombre_forma_pago) LIKE '%efectivo%'
        AND v.estatus_venta::text = 'Completada'
    ''', params: params);
    final efVentas = parseDecimal(
      resEfectivo.isNotEmpty ? resEfectivo.first.toColumnMap()['efe'] : null,
    );

    // 2b. Devoluciones en efectivo: ventas del turno (o del día) canceladas.
    final resDev = await _db.query('''
      SELECT COALESCE(SUM(pv.monto - COALESCE(pv.cambio,0)), 0) AS dev
      FROM tbl_pagos_venta pv
      JOIN tbl_ventas v ON pv.id_venta = v.id_venta
      JOIN tbl_formas_pago fp ON pv.id_forma_pago = fp.id_forma_pago
      WHERE $whereCorte
        AND LOWER(fp.nombre_forma_pago) LIKE '%efectivo%'
        AND v.estatus_venta::text = 'Cancelada'
    ''', params: params);
    final devoluciones = parseDecimal(resDev.isNotEmpty ? resDev.first.toColumnMap()['dev'] : null);

    // 2c. Corte del día: fondo inicial de todos los turnos abiertos hoy.
    double fondoDia = 0.0;
    if (esDia) {
      final resFondo = await _db.query('''
        SELECT COALESCE(SUM(fondo_inicial), 0) AS fondo
        FROM tbl_cortes_caja
        WHERE DATE(fecha_apertura) = CURRENT_DATE
      ''');
      fondoDia = parseDecimal(resFondo.isNotEmpty ? resFondo.first.toColumnMap()['fondo'] : null);
    }

    // 3. Abonos en efectivo
    final resAbonos = await _db.query('''
      SELECT COALESCE(SUM(a.monto), 0) AS abo
      FROM tbl_abonos_clientes a
      JOIN tbl_formas_pago fp ON a.id_forma_pago = fp.id_forma_pago
      WHERE ${esDia ? "DATE(a.fecha_registro) = CURRENT_DATE" : "a.id_corte = @idCorte"}
        AND LOWER(fp.nombre_forma_pago) LIKE '%efectivo%'
    ''', params: params);
    final efAbonos = parseDecimal(
      resAbonos.isNotEmpty ? resAbonos.first.toColumnMap()['abo'] : null,
    );

    // 4. Desglose por forma de pago
    final resPago = await _db.query('''
      SELECT fp.nombre_forma_pago, COALESCE(SUM(pv.monto - COALESCE(pv.cambio,0)), 0) AS subtotal
      FROM tbl_pagos_venta pv
      JOIN tbl_formas_pago fp ON pv.id_forma_pago = fp.id_forma_pago
      JOIN tbl_ventas v ON pv.id_venta = v.id_venta
      WHERE $whereCorte
        AND v.estatus_venta::text = 'Completada'
      GROUP BY fp.nombre_forma_pago
      ORDER BY subtotal DESC
    ''', params: params);
    final metodosMap = <String, double>{};
    for (final r in resPago) {
      final m = r.toColumnMap();
      metodosMap[parsePgString(m['nombre_forma_pago'])] =
          parseDecimal(m['subtotal']);
    }

    // 5. Ventas y ganancia por departamento (la ganancia total es la suma de
    //    éstas, para que el indicador coincida con el desglose).
    final resDept = await _db.query('''
      SELECT COALESCE(d.nombre_departamento, '$etiquetaSinDepartamento') AS depto,
             COALESCE(SUM(dv.importe), 0) AS subtotal,
             ROUND(COALESCE(SUM(dv.importe - dv.cantidad * dv.costo_unitario), 0), 2) AS ganancia
      FROM tbl_detalle_ventas dv
      JOIN tbl_ventas v ON dv.id_venta = v.id_venta
      LEFT JOIN tbl_productos p ON dv.id_producto = p.id_producto
      LEFT JOIN tbl_departamentos d ON p.id_departamento = d.id_departamento
      WHERE $whereCorte
        AND v.estatus_venta::text = 'Completada'
      GROUP BY d.nombre_departamento
      ORDER BY subtotal DESC
    ''', params: params);
    final deptos = resDept
        .map((r) {
          final m = r.toColumnMap();
          return {
            'nombre': parsePgString(m['depto'], defaultValue: etiquetaSinDepartamento),
            'subtotal': parseDecimal(m['subtotal']),
            'ganancia': _centavos(parseDecimal(m['ganancia'])),
          };
        })
        .toList();
    final ganancias = deptos
        .map((d) => {'nombre': d['nombre'], 'ganancia': d['ganancia']})
        .toList()
      ..sort((a, b) => (b['ganancia'] as double).compareTo(a['ganancia'] as double));

    return _ResumenCorte(
      ventasTotales: totalVentas,
      ventasEfectivo: efVentas,
      devolucionesEfectivo: devoluciones,
      fondoCaja: fondoDia,
      abonosEfectivo: efAbonos,
      gananciaTotal: sumaGananciaDepartamentos(ganancias),
      numeroVentas: numVentas,
      ventasPorMetodo: metodosMap,
      ventasPorDepartamento: deptos,
      gananciaPorDepartamento: ganancias,
    );
  }

  Future<List<MovimientoCaja>> obtenerMovimientos({
    required int idCorte,
    bool esDia = false,
  }) async {
    if (_db.isCloudOnlyMode) {
      PostgrestFilterBuilder query = _db.supabase
          .from('tbl_movimientos_caja')
          .select();

      if (esDia) {
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();
        query = query.gte('fecha_registro', todayStart);
      } else {
        query = query.eq('id_corte', idCorte);
      }

      final res = await query.order('fecha_registro', ascending: false);
      return (res as List)
          .map((r) => MovimientoCaja.fromMap(r as Map<String, dynamic>))
          .toList();
    }

    final res = await _db.query(
      esDia
          ? '''SELECT * FROM tbl_movimientos_caja
               WHERE DATE(fecha_registro) = CURRENT_DATE
               ORDER BY fecha_registro DESC'''
          : '''SELECT * FROM tbl_movimientos_caja
               WHERE id_corte = @idCorte
               ORDER BY fecha_registro DESC''',
      params: esDia ? const <String, dynamic>{} : {'idCorte': idCorte},
    );
    return res.map((r) => MovimientoCaja.fromMap(r.toColumnMap())).toList();
  }
}

// ─────────────────────────────── WIDGET PRINCIPAL ─────────────────────────

/// Vista del módulo de Corte (Corte de Caja / Turno estilo Eleventa Punto de Venta).
/// Conectada a PostgreSQL local con arquitectura Offline-First.
class CorteView extends StatefulWidget {
  const CorteView({super.key});

  @override
  State<CorteView> createState() => _CorteViewState();
}

class _CorteViewState extends State<CorteView> {
  // ── estado ──
  String _tipoCorte = 'cajero';
  bool _cargando = true;
  String? _error;

  CorteCaja? _corteActivo;
  _ResumenCorte _resumen = const _ResumenCorte();
  List<MovimientoCaja> _movimientos = [];

  late final _CorteResumenDB _repo;

  // ── inicialización ──
  @override
  void initState() {
    super.initState();
    _repo = _CorteResumenDB(DatabaseService.instance);
    _cargarDatos();
  }

  Future<void> _cargarDatos() async {
    if (!mounted) return;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final corte = await CortesCajaRepository.instance.continuarCorteAbierto();
      _corteActivo = corte;

      // El corte de cajero necesita el turno abierto; el del día consolida
      // todos los turnos de hoy y se puede consultar aunque no haya turno.
      if (corte != null || _tipoCorte == 'dia') {
        final resumen = await _repo.obtenerResumen(
          idCorte: corte?.idCorte ?? 0,
          esDia: _tipoCorte == 'dia',
        );
        final movs = await _repo.obtenerMovimientos(
          idCorte: corte?.idCorte ?? 0,
          esDia: _tipoCorte == 'dia',
        );
        if (mounted) {
          setState(() {
            _resumen = resumen;
            _movimientos = movs;
            _cargando = false;
          });
        }
      } else {
        if (mounted) setState(() => _cargando = false);
      }
    } catch (e, st) {
      dev.log('[CorteView] Error cargando datos: $e', error: e, stackTrace: st);
      if (mounted) setState(() {
        _error = e.toString();
        _cargando = false;
      });
    }
  }

  // ── formatos ──
  String _fm(double v) => '\$${v.toStringAsFixed(2)}';

  String _fmFecha(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

  // ── acciones ──
  void _mostrarDialogoCerrarTurno() {
    final c = _corteActivo;
    if (c == null) {
      _mostrarMensaje('No hay un corte abierto para cerrar.');
      return;
    }
    final efectivoContadoCtrl = TextEditingController();
    final efectivoEsperado = c.efectivoEsperado;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final contado =
              double.tryParse(efectivoContadoCtrl.text.replaceAll(',', '')) ??
                  0.0;
          final diferencia = contado - efectivoEsperado;

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Row(
              children: [
                Icon(Icons.lock_clock_rounded, color: AppColors.corteIcon),
                SizedBox(width: 8),
                Text('Cerrar Turno / Arqueo de Caja'),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Efectivo esperado en caja:',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        Text(
                          _fm(efectivoEsperado),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppColors.corteIcon,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: efectivoContadoCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    autofocus: true,
                    onChanged: (_) => setModalState(() {}),
                    decoration: const InputDecoration(
                      labelText: '¿Cuánto efectivo hay físicamente en caja?',
                      prefixText: '\$ ',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Diferencia:',
                          style: TextStyle(fontWeight: FontWeight.w500)),
                      Text(
                        diferencia == 0.0
                            ? 'Exacto (\$0.00)'
                            : (diferencia > 0
                                ? '+ ${_fm(diferencia)} (Sobrante)'
                                : '- ${_fm(diferencia.abs())} (Faltante)'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: diferencia == 0.0
                              ? AppColors.success
                              : (diferencia > 0
                                  ? Colors.blue
                                  : AppColors.error),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.corteIcon,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  Navigator.pop(ctx);
                  try {
                    // Registra la diferencia como Entrada/Salida del corte
                    // a nombre de quien cierra (igual que al salir de la app).
                    final u = AuthRepository.instance.usuarioActual;
                    await CortesCajaRepository.instance.cerrarTurnoConArqueo(
                      idUsuario: u?.idUsuario ?? c.idUsuario,
                      nombreUsuario: u == null
                          ? (c.nombreUsuario ?? 'Usuario')
                          : (u.nombreCompleto.isNotEmpty ? u.nombreCompleto : u.nombreUsuario),
                      efectivoContado: contado,
                    );
                    CortesCajaRepository.instance.limpiarCorte();
                    _cargarDatos();
                  } catch (e) {
                    _mostrarMensaje('Error al cerrar turno: $e');
                    return;
                  }
                  // H02: sincronización obligatoria al cierre. Un fallo aquí
                  // no revierte ni impide el cierre ya guardado.
                  final dif = _fm(diferencia);
                  if (DatabaseService.instance.isCloudOnlyMode) {
                    _mostrarMensaje('Turno cerrado. Diferencia: $dif');
                    return;
                  }
                  _mostrarMensaje('Turno cerrado. Sincronizando con la nube...');
                  final sincronizado = await SyncService.instance
                      .sincronizarYVerificar(SyncService.tablasCierreCorte);
                  _mostrarMensaje(mensajeCierreTurno(
                    sincronizado: sincronizado,
                    diferencia: dif,
                  ));
                },
                child: const Text('Confirmar y Cerrar Turno'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _mostrarVistaPreviaImpresion() {
    final c = _corteActivo;
    final esCajero = _tipoCorte == 'cajero' && c != null;
    final entradas = _movimientos
        .where((m) => m.tipoMovimiento == 'Entrada')
        .fold(0.0, (a, m) => a + m.monto);
    final salidas = _movimientos
        .where((m) => m.tipoMovimiento == 'Salida')
        .fold(0.0, (a, m) => a + m.monto);
    final ventasEfectivoBrutas =
        _resumen.ventasEfectivo + _resumen.devolucionesEfectivo;
    final fondo = esCajero ? c.fondoInicial : _resumen.fondoCaja;
    final horaActual = TimeOfDay.now().format(context);
    final fechaActual = _fmFecha(DateTime.now());

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Row(
          children: [
            Icon(Icons.receipt_rounded, color: AppColors.corteIcon),
            SizedBox(width: 8),
            Text('Ticket de Corte de Caja'),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFAFAFA),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Center(
                    child: Text('ABARROTES 3M',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                  const Center(
                    child: Text('PUNTO DE VENTA',
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                  ),
                  const Divider(height: 24),
                  Text(
                      'Tipo: ${_tipoCorte == 'cajero' ? 'CORTE DE CAJERO' : 'CORTE DEL DÍA'}'),
                  Text('Fecha: $fechaActual  Hora: $horaActual'),
                  if (esCajero) ...[
                    Text(
                        'Apertura: ${_fmFecha(c.fechaApertura)}  Cajero: ${c.nombreUsuario ?? ''}'),
                    Text('Corte #${c.idCorte}'),
                  ],
                  const Divider(height: 20),
                  _buildFilaTicket('Ventas Totales:',
                      _fm(_resumen.ventasTotales)),
                  _buildFilaTicket('Fondo Inicial:', _fm(fondo)),
                  _buildFilaTicket(
                      'Ventas en Efectivo:', _fm(ventasEfectivoBrutas)),
                  _buildFilaTicket('Abonos en Efectivo:',
                      _fm(_resumen.abonosEfectivo)),
                  _buildFilaTicket(
                      'Entradas de Efectivo:', '+ ${_fm(entradas)}'),
                  _buildFilaTicket(
                      'Salidas de Efectivo:', '- ${_fm(salidas)}'),
                  _buildFilaTicket('Devoluciones en Efectivo:',
                      '- ${_fm(_resumen.devolucionesEfectivo)}'),
                  const Divider(height: 20),
                  _buildFilaTicket(
                        'TOTAL EN CAJA:',
                        _fm(totalDineroEnCaja(
                          fondo: fondo,
                          ventasEfectivo: ventasEfectivoBrutas,
                          abonosEfectivo: _resumen.abonosEfectivo,
                          entradas: entradas,
                          salidas: salidas,
                          devolucionesEfectivo: _resumen.devolucionesEfectivo,
                        )),
                        esTotal: true),
                  _buildFilaTicket(
                      'GANANCIA:', _fm(_resumen.gananciaTotal)),
                  const SizedBox(height: 12),
                  const Center(
                    child: Text('*** Fin del Reporte de Corte ***',
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.print_rounded, size: 18),
            label: const Text('Imprimir'),
            onPressed: () {
              Navigator.pop(ctx);
              _mostrarMensaje(
                  'Enviando reporte de corte a la impresora térmica...');
            },
          ),
        ],
      ),
    );
  }

  // ── helpers de UI ──
  Widget _buildFilaTicket(String label, String valor,
      {bool esTotal = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(
                fontSize: esTotal ? 13 : 12,
                fontWeight:
                    esTotal ? FontWeight.bold : FontWeight.normal,
              )),
          Text(valor,
              style: TextStyle(
                fontSize: esTotal ? 14 : 12,
                fontWeight:
                    esTotal ? FontWeight.bold : FontWeight.w600,
                color: esTotal ? AppColors.corteIcon : Colors.black87,
              )),
        ],
      ),
    );
  }

  void _mostrarMensaje(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: AppColors.corteIcon,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── BUILD ──
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildBarraSubOpciones(),
        Expanded(
          child: _cargando
              ? const Center(
                  child: CircularProgressIndicator(color: AppColors.corteIcon))
              : _error != null
                  ? _buildError()
                  : _corteActivo == null && _tipoCorte == 'cajero'
                      ? _buildSinCorte()
                      : _buildContenido(),
        ),
      ],
    );
  }

  Widget _buildError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 48, color: AppColors.error),
          const SizedBox(height: 12),
          Text('Error al cargar datos',
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(_error ?? '', style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _cargarDatos,
            icon: const Icon(Icons.refresh),
            label: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }

  Widget _buildSinCorte() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.point_of_sale_outlined,
              size: 64, color: Color(0xFFCBD5E1)),
          const SizedBox(height: 16),
          const Text(
            'No hay un corte de caja abierto',
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF475569)),
          ),
          const SizedBox(height: 8),
          const Text(
            'Inicia un nuevo corte para comenzar a registrar ventas.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.corteIcon,
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Iniciar Corte Nuevo'),
            onPressed: _mostrarDialogoIniciarCorte,
          ),
        ],
      ),
    );
  }

  void _mostrarDialogoIniciarCorte() {
    final fondoCtrl = TextEditingController(text: '500.00');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Row(
          children: [
            Icon(Icons.play_circle_outline, color: AppColors.corteIcon),
            SizedBox(width: 8),
            Text('Iniciar Nuevo Corte'),
          ],
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Ingresa el fondo inicial de caja para comenzar el turno.',
                style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: fondoCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Fondo inicial de caja',
                  prefixText: '\$ ',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.corteIcon,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final fondo =
                  double.tryParse(fondoCtrl.text.replaceAll(',', '')) ??
                      500.0;
              Navigator.pop(ctx);
              try {
                // Intentar obtener id_usuario del session actual
                // (usado el id del repositorio de auth o default 1)
                final corte =
                    await CortesCajaRepository.instance.iniciarCorteNuevo(
                  idUsuario: 1, // TODO: reemplazar con usuario de sesión activa
                  fondoInicial: fondo,
                );
                _mostrarMensaje(
                    'Corte #${corte.idCorte} iniciado. Fondo: ${_fm(fondo)}');
                _cargarDatos();
              } catch (e) {
                _mostrarMensaje('Error al iniciar corte: $e');
              }
            },
            child: const Text('Iniciar Turno'),
          ),
        ],
      ),
    );
  }

  Widget _buildContenido() {
    return Container(
      color: const Color(0xFFF8F9FA),
      child: SingleChildScrollView(
        padding:
            const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildEncabezadoCorte(),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildColumnaIzquierda()),
                const SizedBox(width: 24),
                Expanded(child: _buildColumnaDerecha()),
              ],
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  // ── BARRA SUB-OPCIONES ──
  Widget _buildBarraSubOpciones() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border:
            Border(bottom: BorderSide(color: Color(0xFFD9DDE2), width: 1)),
      ),
      padding:
          const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
      child: Row(
        children: [
          _buildBotonSubOpcion(
              id: 'cajero',
              titulo: 'Hacer corte de cajero',
              icono: Icons.content_cut_rounded),
          const SizedBox(width: 8),
          _buildBotonSubOpcion(
              id: 'dia',
              titulo: 'Hacer corte del día',
              icono: Icons.today_rounded),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 18),
            tooltip: 'Actualizar datos',
            onPressed: _cargarDatos,
            color: const Color(0xFF64748B),
          ),
        ],
      ),
    );
  }

  Widget _buildBotonSubOpcion({
    required String id,
    required String titulo,
    required IconData icono,
  }) {
    final bool sel = _tipoCorte == id;
    return InkWell(
      onTap: () {
        setState(() => _tipoCorte = id);
        _cargarDatos();
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color:
              sel ? const Color(0xFFF1F3F5) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: sel
                ? const Color(0xFFCBD5E1)
                : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono,
                size: 16,
                color: sel
                    ? AppColors.corteIcon
                    : const Color(0xFF64748B)),
            const SizedBox(width: 8),
            Text(
              titulo,
              style: TextStyle(
                fontSize: 13,
                fontWeight:
                    sel ? FontWeight.bold : FontWeight.w500,
                color: sel
                    ? AppColors.textPrimary
                    : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── ENCABEZADO ──
  Widget _buildEncabezadoCorte() {
    final c = _corteActivo;
    final esCajero = _tipoCorte == 'cajero' && c != null;
    final String titulo = esCajero
        ? 'Corte de Cajero — Turno #${c.idCorte}'
        : 'Corte del Día (${_fmFecha(DateTime.now())})';
    final String subtitulo = esCajero
        ? 'Apertura: ${_fmFecha(c.fechaApertura)} · Cajero: ${c.nombreUsuario ?? 'N/A'}'
        : 'Todos los turnos y ventas del día actual';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF334155))),
            const SizedBox(height: 3),
            Text(subtitulo,
                style: const TextStyle(
                    fontSize: 13, color: Color(0xFF64748B))),
          ],
        ),
        const Spacer(),
        OutlinedButton.icon(
          onPressed: _mostrarVistaPreviaImpresion,
          icon: const Icon(Icons.print_outlined, size: 16),
          label: const Text('Imprimir',
              style: TextStyle(fontSize: 13)),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF334155),
            side: const BorderSide(
                color: Color(0xFFCBD5E1), width: 1.2),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6)),
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 8),
          ),
        ),
        // Cerrar turno sólo aplica al corte de cajero.
        if (esCajero) ...[
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: _mostrarDialogoCerrarTurno,
          icon:
              const Icon(Icons.lock_clock_outlined, size: 16),
          label: const Text('Cerrar turno...',
              style: TextStyle(fontSize: 13)),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF334155),
            side: const BorderSide(
                color: Color(0xFFCBD5E1), width: 1.2),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6)),
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 8),
          ),
        ),
        ],
      ],
    );
  }

  // ── COLUMNA IZQUIERDA ──
  Widget _buildColumnaIzquierda() {
    final c = _corteActivo;
    final esCajero = _tipoCorte == 'cajero' && c != null;
    final totalEntradas = _movimientos
        .where((m) => m.tipoMovimiento == 'Entrada')
        .fold(0.0, (a, m) => a + m.monto);
    final totalSalidas = _movimientos
        .where((m) => m.tipoMovimiento == 'Salida')
        .fold(0.0, (a, m) => a + m.monto);
    // Efectivo de todas las ventas del turno (las canceladas se restan aparte).
    final ventasEfectivoBrutas =
        _resumen.ventasEfectivo + _resumen.devolucionesEfectivo;
    // Fondo: el del turno, o la suma de los turnos abiertos hoy en el corte del día.
    final fondo = esCajero ? c.fondoInicial : _resumen.fondoCaja;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildEncabezadoMetrica(
          icono: Icons.attach_money_rounded,
          titulo: 'Ventas Totales (${_resumen.numeroVentas} tickets)',
          valor: _fm(_resumen.ventasTotales),
          colorValor: const Color(0xFF0284C7),
        ),

        // Dinero en Caja (sólo lectura): con los movimientos del turno en el
        // corte de cajero, o de todos los turnos de hoy en el corte del día.
        // No se edita desde aquí.
        ...[
          const SizedBox(height: 20),
          _buildSeccionTitulo(Icons.calculate_outlined, 'Dinero en Caja'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                _buildFilaDinero(esCajero ? 'Fondo de caja' : 'Fondo de caja (turnos del día)', _fm(fondo)),
                _buildFilaDinero('Ventas en Efectivo',
                    '+ ${_fm(ventasEfectivoBrutas)}',
                    colorValor: AppColors.success),
                _buildFilaDinero('Abonos en efectivo',
                    '+ ${_fm(_resumen.abonosEfectivo)}',
                    colorValor: AppColors.success),
                _buildFilaDinero('Entradas', '+ ${_fm(totalEntradas)}',
                    colorValor: AppColors.success),
                _buildFilaDinero('Salidas', '- ${_fm(totalSalidas)}',
                    colorValor: AppColors.error),
                _buildFilaDinero('Devoluciones en efectivo',
                    '- ${_fm(_resumen.devolucionesEfectivo)}',
                    colorValor: AppColors.error),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Total en Caja:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    Text(
                      _fm(totalDineroEnCaja(
                        fondo: fondo,
                        ventasEfectivo: ventasEfectivoBrutas,
                        abonosEfectivo: _resumen.abonosEfectivo,
                        entradas: totalEntradas,
                        salidas: totalSalidas,
                        devolucionesEfectivo: _resumen.devolucionesEfectivo,
                      )),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Color(0xFF1E293B)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),

        // Entradas de efectivo (sólo informativo)
        _buildSeccionTitulo(
            Icons.arrow_downward_rounded, 'Entradas de efectivo'),
        const SizedBox(height: 8),
        _movimientos.any((m) => m.tipoMovimiento == 'Entrada')
            ? _buildListaMovimientos(
                _movimientos
                    .where((m) => m.tipoMovimiento == 'Entrada')
                    .toList())
            : _buildCajaInformativa(
                '- No hubo Entradas en Efectivo -'),

        const SizedBox(height: 20),

        // Ventas por Departamento
        _buildSeccionTitulo(
            Icons.folder_outlined, 'Ventas por Departamento'),
        const SizedBox(height: 8),
        _resumen.ventasPorDepartamento.isEmpty
            ? _buildCajaInformativa(
                '- No se registró ninguna venta -')
            : _buildListaDepartamentos(
                _resumen.ventasPorDepartamento),

        // Ganancia por Departamento (corte del día)
        if (!esCajero) ...[
          const SizedBox(height: 20),
          _buildSeccionTitulo(
              Icons.trending_up_rounded, 'Ganancia por Departamento'),
          const SizedBox(height: 8),
          _resumen.gananciaPorDepartamento.isEmpty
              ? _buildCajaInformativa(
                  '- No se registró ninguna venta -')
              : _buildListaDepartamentos(
                  _resumen.gananciaPorDepartamento,
                  clave: 'ganancia'),
        ],
      ],
    );
  }

  // ── COLUMNA DERECHA ──
  Widget _buildColumnaDerecha() {
    final totalSalidas = _movimientos
        .where((m) => m.tipoMovimiento == 'Salida')
        .fold(0.0, (a, m) => a + m.monto);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildEncabezadoMetrica(
          icono: Icons.bar_chart_rounded,
          titulo: 'Ganancia',
          valor: _fm(_resumen.gananciaTotal),
          colorValor: const Color(0xFF0284C7),
        ),
        const SizedBox(height: 20),

        // Desglose por método de pago
        _buildSeccionTitulo(
            Icons.shopping_cart_outlined, 'Ventas por Método de Pago'),
        const SizedBox(height: 10),
        _resumen.ventasPorMetodo.isEmpty
            ? _buildCajaInformativa('- No se registró ninguna venta -')
            : Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border:
                      Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    ..._resumen.ventasPorMetodo.entries.map(
                      (e) => _buildFilaDinero(
                          e.key, '+ ${_fm(e.value)}',
                          colorValor: AppColors.success),
                    ),
                    const Divider(height: 18),
                    Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total:',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                        Text(
                          _fm(_resumen.ventasTotales),
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Color(0xFF1E293B)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

        const SizedBox(height: 20),

        // Salidas de efectivo
        _buildSeccionTitulo(
            Icons.arrow_upward_rounded, 'Salidas de Efectivo'),
        const SizedBox(height: 8),
        _movimientos.any((m) => m.tipoMovimiento == 'Salida')
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _buildListaMovimientos(
                    _movimientos
                        .where((m) => m.tipoMovimiento == 'Salida')
                        .toList(),
                  ),
                  const SizedBox(height: 4),
                  Text('Total salidas: ${_fm(totalSalidas)}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppColors.error)),
                ],
              )
            : _buildCajaInformativa(
                '- No hubo Salidas en Efectivo -'),

        const SizedBox(height: 20),

        // Pagos de Créditos (abonos)
        _buildSeccionTitulo(
            Icons.group_outlined, 'Abonos de Créditos'),
        const SizedBox(height: 8),
        _buildCajaInformativa(
          _resumen.abonosEfectivo > 0
              ? 'Total recibido en efectivo: ${_fm(_resumen.abonosEfectivo)}'
              : '- No se recibieron abonos en este turno -',
        ),
      ],
    );
  }

  // ── WIDGETS HELPER ──
  Widget _buildEncabezadoMetrica({
    required IconData icono,
    required String titulo,
    required String valor,
    required Color colorValor,
  }) {
    return Row(
      children: [
        Icon(icono, size: 24, color: const Color(0xFF475569)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(titulo,
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF334155))),
        ),
        Text(valor,
            style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
                color: colorValor)),
      ],
    );
  }

  Widget _buildSeccionTitulo(IconData icono, String titulo) {
    return Row(
      children: [
        Icon(icono, size: 18, color: const Color(0xFF475569)),
        const SizedBox(width: 8),
        Text(titulo,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Color(0xFF334155))),
      ],
    );
  }

  Widget _buildFilaDinero(
    String label,
    String valor, {
    Color? colorValor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12.5, color: Color(0xFF475569))),
          Text(valor,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colorValor ?? const Color(0xFF334155))),
        ],
      ),
    );
  }

  Widget _buildCajaInformativa(String mensaje, {String? subtotal}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Container(
          width: double.infinity,
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Center(
            child: Text(
              mensaje,
              style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                  fontStyle: FontStyle.italic),
            ),
          ),
        ),
        if (subtotal != null) ...[
          const SizedBox(height: 4),
          Text(subtotal,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF475569))),
        ],
      ],
    );
  }

  Widget _buildListaMovimientos(List<MovimientoCaja> movs) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: movs.map((m) {
          final esEntrada = m.tipoMovimiento == 'Entrada';
          return Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                    esEntrada
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    size: 14,
                    color: esEntrada
                        ? AppColors.success
                        : AppColors.error),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(m.concepto,
                        style: const TextStyle(fontSize: 12))),
                Text(
                    '${esEntrada ? '+' : '-'} ${_fm(m.monto)}',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: esEntrada
                            ? AppColors.success
                            : AppColors.error)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildListaDepartamentos(
      List<Map<String, dynamic>> deptos, {String clave = 'subtotal'}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: deptos.map((d) {
          return Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 6),
            child: Row(
              children: [
                const Icon(Icons.folder_outlined,
                    size: 14, color: Color(0xFF64748B)),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(
                        d['nombre']?.toString() ??
                            etiquetaSinDepartamento,
                        style: const TextStyle(fontSize: 12))),
                Text(
                    _fm((d[clave] as double?) ?? 0.0),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155))),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// Mensaje al cerrar un turno en modo local según el resultado de la
/// sincronización (H02).
String mensajeCierreTurno({required bool sincronizado, required String diferencia}) {
  if (sincronizado) {
    return 'Turno cerrado y sincronizado con la nube. Diferencia: $diferencia';
  }
  return 'Turno cerrado. Quedan datos pendientes de subir; se enviarán al '
      'recuperar conexión. Diferencia: $diferencia';
}
