import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import '../models/cliente_db.dart';
import '../models/producto.dart';
import '../models/promocion.dart';
import '../repositories/catalogos_repository.dart';
import '../repositories/productos_repository.dart';

/// Modelo de partida dentro de un ticket de venta en el POS.
class ItemVenta {
  final int? idProducto;
  String codigo;
  String descripcion;
  double precioVenta;
  double? precioMayoreo;
  double? cantidadMayoreo;
  double costoUnitario;
  double cantidad;
  double existencia;
  bool usaInventario;
  String tipoVenta; // 'Unidad' | 'Granel'
  List<Promocion> promociones;
  bool promocionesCargadas;
  bool promocionesCargando;
  String? promocionesError;
  bool forzarMayoreo;

  ItemVenta({
    this.idProducto,
    required this.codigo,
    required this.descripcion,
    required this.precioVenta,
    this.precioMayoreo,
    this.cantidadMayoreo,
    this.costoUnitario = 0.0,
    this.cantidad = 1.0,
    this.existencia = 100.0,
    this.usaInventario = true,
    this.tipoVenta = 'Unidad',
    this.promociones = const [],
    this.promocionesCargadas = true,
    this.promocionesCargando = false,
    this.promocionesError,
    this.forzarMayoreo = false,
  });

  /// Sincroniza los parámetros del producto manteniendo la cantidad actual.
  void actualizarDesdeProducto(Producto p) {
    codigo = p.codigoBarras;
    descripcion = p.descripcion;
    precioVenta = p.precioVenta;
    precioMayoreo = p.precioMayoreo;
    cantidadMayoreo = p.cantidadMayoreo;
    costoUnitario = p.precioCosto;
    existencia = p.existencia;
    usaInventario = p.usaInventario;
    tipoVenta = p.tipoVenta;
    if (p.precioMayoreo == null || p.precioMayoreo! <= 0) {
      forzarMayoreo = false;
    }
  }

  /// Precio unitario efectivo: considera el switch manual o automático de mayoreo.
  double get precioEfectivo {
    if (forzarMayoreo && precioMayoreo != null && precioMayoreo! > 0) {
      return precioMayoreo!;
    }
    if (precioMayoreo != null &&
        cantidadMayoreo != null &&
        cantidadMayoreo! > 0 &&
        cantidad >= cantidadMayoreo!) {
      return precioMayoreo!;
    }
    return precioVenta;
  }

  Promocion? get promocionAplicada {
    Promocion? mejor;
    var mayorDescuento = 0.0;
    for (final promocion in promociones) {
      final descuento = descuentoParaPromocion(promocion);
      if (descuento > mayorDescuento) {
        mejor = promocion;
        mayorDescuento = descuento;
      }
    }
    return mejor;
  }

  double descuentoParaPromocion(Promocion promocion) {
    final subtotal = precioEfectivo * cantidad;
    if (subtotal <= 0 || cantidad < promocion.cantidadMinima) return 0;

    switch (promocion.tipoPromocion.toLowerCase()) {
      case 'porcentaje':
        return (subtotal * promocion.valorDescuento / 100)
            .clamp(0.0, subtotal)
            .toDouble();
      case 'monto':
        if (promocion.cantidadMinima <= 0) return 0;
        final paquetes = (cantidad / promocion.cantidadMinima).floorToDouble();
        return (paquetes * promocion.valorDescuento)
            .clamp(0.0, subtotal)
            .toDouble();
      case 'multiple':
        final cantidadPaga = promocion.cantidadPaga;
        if (promocion.cantidadMinima <= 0 ||
            cantidadPaga == null ||
            cantidadPaga < 0 ||
            cantidadPaga >= promocion.cantidadMinima) {
          return 0;
        }
        final paquetes = (cantidad / promocion.cantidadMinima).floorToDouble();
        final unidadesGratis =
            paquetes * (promocion.cantidadMinima - cantidadPaga);
        return (precioEfectivo * unidadesGratis)
            .clamp(0.0, subtotal)
            .toDouble();
      default:
        return 0;
    }
  }

  double get descuentoPromocional {
    final promocion = promocionAplicada;
    return promocion == null ? 0 : descuentoParaPromocion(promocion);
  }

  double get importe =>
      math.max(0.0, precioEfectivo * cantidad - descuentoPromocional);

  ItemVenta copyWith({
    int? idProducto,
    String? codigo,
    String? descripcion,
    double? precioVenta,
    double? precioMayoreo,
    double? cantidadMayoreo,
    double? costoUnitario,
    double? cantidad,
    double? existencia,
    bool? usaInventario,
    String? tipoVenta,
    List<Promocion>? promociones,
    bool? promocionesCargadas,
    bool? promocionesCargando,
    String? promocionesError,
    bool? forzarMayoreo,
  }) {
    return ItemVenta(
      idProducto: idProducto ?? this.idProducto,
      codigo: codigo ?? this.codigo,
      descripcion: descripcion ?? this.descripcion,
      precioVenta: precioVenta ?? this.precioVenta,
      precioMayoreo: precioMayoreo ?? this.precioMayoreo,
      cantidadMayoreo: cantidadMayoreo ?? this.cantidadMayoreo,
      costoUnitario: costoUnitario ?? this.costoUnitario,
      cantidad: cantidad ?? this.cantidad,
      existencia: existencia ?? this.existencia,
      usaInventario: usaInventario ?? this.usaInventario,
      tipoVenta: tipoVenta ?? this.tipoVenta,
      promociones: promociones ?? this.promociones,
      promocionesCargadas: promocionesCargadas ?? this.promocionesCargadas,
      promocionesCargando: promocionesCargando ?? this.promocionesCargando,
      promocionesError: promocionesError ?? this.promocionesError,
      forzarMayoreo: forzarMayoreo ?? this.forzarMayoreo,
    );
  }
}

/// Representación en memoria de un ticket abierto en paralelo (Eleventa Multi-ticket).
class TicketVenta {
  final String id;
  String nombre;
  final List<ItemVenta> items;
  ClienteDB? cliente;
  int filaSeleccionada;

  TicketVenta({
    required this.id,
    required this.nombre,
    List<ItemVenta>? items,
    this.cliente,
    this.filaSeleccionada = 0,
  }) : items = items ?? [];

  double get total => items.fold(0.0, (acc, item) => acc + item.importe);
  double get totalProductos =>
      items.fold(0.0, (acc, item) => acc + item.cantidad);
}

/// Controlador global persistente para el módulo de Ventas (fuera del árbol de la vista).
/// Permite conservar todos los tickets abiertos intactos al navegar por otras pestañas.
class VentasController extends ChangeNotifier {
  static VentasController? _instance;
  static VentasController get instance => _instance ??= VentasController();

  final List<TicketVenta> _tickets = [TicketVenta(id: '1', nombre: 'Ticket 1')];
  int _ticketActivoIndex = 0;
  int _contadorSiguienteTicket = 2;

  List<TicketVenta> get tickets => List.unmodifiable(_tickets);
  int get ticketActivoIndex => _ticketActivoIndex;

  TicketVenta get ticketActivo {
    if (_ticketActivoIndex < 0 || _ticketActivoIndex >= _tickets.length) {
      _ticketActivoIndex = 0;
    }
    return _tickets[_ticketActivoIndex];
  }

  String sugerirNombreNuevoTicket() {
    return 'Ticket $_contadorSiguienteTicket';
  }

  /// Crea un nuevo ticket en paralelo y lo activa inmediatamente (F6 - Pendiente).
  void crearTicket([String? nombre]) {
    final nuevoNombre = (nombre != null && nombre.trim().isNotEmpty)
        ? nombre.trim()
        : sugerirNombreNuevoTicket();
    final nuevoId = DateTime.now().millisecondsSinceEpoch.toString();
    final nuevoTicket = TicketVenta(id: nuevoId, nombre: nuevoNombre);

    _tickets.add(nuevoTicket);
    _ticketActivoIndex = _tickets.length - 1;
    _contadorSiguienteTicket++;
    notifyListeners();
  }

  /// Cambia al ticket especificado por índice (F5 - Cambiar).
  void cambiarTicket(int index) {
    if (index >= 0 && index < _tickets.length) {
      _ticketActivoIndex = index;
      notifyListeners();
    }
  }

  /// Cierra un ticket. Si es el único, lo vacía en lugar de dejar la app sin tickets.
  void cerrarTicket(int index) {
    if (index < 0 || index >= _tickets.length) return;

    if (_tickets.length > 1) {
      _tickets.removeAt(index);
      if (_ticketActivoIndex >= _tickets.length) {
        _ticketActivoIndex = _tickets.length - 1;
      }
    } else {
      _tickets[0].items.clear();
      _tickets[0].cliente = null;
      _tickets[0].nombre = 'Ticket 1';
      _tickets[0].filaSeleccionada = 0;
    }
    notifyListeners();
  }

  /// Agrega un [Producto] de la base de datos al ticket activo.
  void agregarProducto(Producto p, {double cantidad = 1.0}) {
    final ticket = ticketActivo;
    final existenteIndex = ticket.items.indexWhere(
      (it) =>
          (it.idProducto != null && it.idProducto == p.idProducto) ||
          it.codigo == p.codigoBarras,
    );
    late final ItemVenta item;
    if (existenteIndex >= 0) {
      item = ticket.items[existenteIndex];
      item.actualizarDesdeProducto(p);
      item.cantidad += cantidad;
      ticket.filaSeleccionada = existenteIndex;
    } else {
      item = ItemVenta(
        idProducto: p.idProducto,
        codigo: p.codigoBarras,
        descripcion: p.descripcion,
        precioVenta: p.precioVenta,
        precioMayoreo: p.precioMayoreo,
        cantidadMayoreo: p.cantidadMayoreo,
        costoUnitario: p.precioCosto,
        cantidad: cantidad,
        existencia: p.existencia,
        usaInventario: p.usaInventario,
        tipoVenta: p.tipoVenta,
        promocionesCargadas: false,
      );
      ticket.items.add(item);
      ticket.filaSeleccionada = ticket.items.length - 1;
    }
    notifyListeners();
    if (!item.promocionesCargadas && !item.promocionesCargando) {
      item.promocionesCargando = true;
      item.promocionesError = null;
      notifyListeners();
      unawaited(_cargarPromociones(ticket, item));
    }
  }

  /// Actualiza los datos y promociones vigentes de los productos en todos los tickets abiertos.
  Future<void> refrescarTickets({
    Future<List<Producto>> Function(List<int> ids)? cargarProductos,
    Future<Map<int, List<Promocion>>> Function(List<int> ids)? cargarPromociones,
  }) async {
    final ids = <int>{};
    for (final ticket in _tickets) {
      for (final item in ticket.items) {
        if (item.idProducto != null && item.codigo != 'ART-COMUN') {
          ids.add(item.idProducto!);
        }
      }
    }
    if (ids.isEmpty) return;

    final idList = ids.toList();
    try {
      final results = await Future.wait([
        (cargarProductos ?? ProductosRepository.instance.obtenerPorIds)(idList),
        (cargarPromociones ??
            CatalogosRepository.instance.obtenerPromocionesVigentesPorProductos)(
          idList,
        ),
      ]);

      final productos = results[0] as List<Producto>;
      final promosPorId = results[1] as Map<int, List<Promocion>>;
      final productosPorId = <int, Producto>{
        for (final p in productos) p.idProducto: p,
      };

      var huboCambios = false;
      for (final ticket in _tickets) {
        for (final item in ticket.items) {
          final idProd = item.idProducto;
          if (idProd == null || item.codigo == 'ART-COMUN') continue;

          final prod = productosPorId[idProd];
          if (prod != null) {
            item.actualizarDesdeProducto(prod);
            huboCambios = true;
          }
          if (promosPorId.containsKey(idProd)) {
            item.promociones = promosPorId[idProd]!;
            item.promocionesCargadas = true;
            item.promocionesCargando = false;
            item.promocionesError = null;
            huboCambios = true;
          }
        }
      }

      if (huboCambios) {
        notifyListeners();
      }
    } catch (_) {
      // No interrumpir el flujo de ventas si falla la actualización en segundo plano.
    }
  }

  Future<void> _cargarPromociones(TicketVenta ticket, ItemVenta item) async {
    try {
      final promociones = await CatalogosRepository.instance
          .obtenerPromocionesVigentes(item.idProducto!);
      if (!_contieneItem(ticket, item)) return;
      item.promociones = promociones;
      item.promocionesCargadas = true;
      item.promocionesError = null;
    } catch (e) {
      if (!_contieneItem(ticket, item)) return;
      item.promocionesError = e.toString();
    } finally {
      if (_contieneItem(ticket, item)) {
        item.promocionesCargando = false;
        notifyListeners();
      }
    }
  }

  bool _contieneItem(TicketVenta ticket, ItemVenta item) {
    return _tickets.contains(ticket) && ticket.items.contains(item);
  }

  /// Agrega directamente un [ItemVenta] (ej. Artículo Común o escaneo manual).
  void agregarItem(ItemVenta item) {
    final existenteIndex = ticketActivo.items.indexWhere(
      (it) => it.codigo == item.codigo,
    );
    if (existenteIndex >= 0 && item.idProducto != null) {
      ticketActivo.items[existenteIndex].cantidad += item.cantidad;
      ticketActivo.filaSeleccionada = existenteIndex;
    } else {
      ticketActivo.items.add(item);
      ticketActivo.filaSeleccionada = ticketActivo.items.length - 1;
    }
    notifyListeners();
  }

  /// Elimina una fila del ticket activo (DEL Borrar Art.).
  void eliminarItem(int index) {
    if (index >= 0 && index < ticketActivo.items.length) {
      ticketActivo.items.removeAt(index);
      if (ticketActivo.filaSeleccionada >= ticketActivo.items.length) {
        ticketActivo.filaSeleccionada = ticketActivo.items.length - 1;
      }
      if (ticketActivo.filaSeleccionada < 0) {
        ticketActivo.filaSeleccionada = 0;
      }
      notifyListeners();
    }
  }

  /// Actualiza la cantidad de una partida del ticket activo.
  void actualizarCantidad(int index, double nuevaCantidad) {
    if (index < 0 || index >= ticketActivo.items.length) return;
    if (nuevaCantidad <= 0) return;
    ticketActivo.items[index].cantidad = nuevaCantidad;
    ticketActivo.filaSeleccionada = index;
    notifyListeners();
  }

  /// Alterna el precio de mayoreo forzado en una partida (F11 Mayoreo).
  void alternarMayoreo(int index) {
    if (index >= 0 && index < ticketActivo.items.length) {
      final it = ticketActivo.items[index];
      if (it.precioMayoreo != null && it.precioMayoreo! > 0) {
        it.forzarMayoreo = !it.forzarMayoreo;
        notifyListeners();
      }
    }
  }

  /// Limpia los artículos del ticket activo (botón Eliminar).
  void limpiarTicketActual() {
    ticketActivo.items.clear();
    ticketActivo.cliente = null;
    ticketActivo.filaSeleccionada = 0;
    notifyListeners();
  }

  /// Vincula o desvincula un cliente del ticket activo.
  void asignarCliente(ClienteDB? cliente) {
    ticketActivo.cliente = cliente;
    notifyListeners();
  }

  /// Navega la selección de filas con el teclado.
  void moverFila(int delta) {
    if (ticketActivo.items.isEmpty) return;
    final nueva = (ticketActivo.filaSeleccionada + delta).clamp(
      0,
      ticketActivo.items.length - 1,
    );
    if (nueva != ticketActivo.filaSeleccionada) {
      ticketActivo.filaSeleccionada = nueva;
      notifyListeners();
    }
  }

  /// Selecciona directamente una fila.
  void seleccionarFila(int index) {
    if (index >= 0 && index < ticketActivo.items.length) {
      ticketActivo.filaSeleccionada = index;
      notifyListeners();
    }
  }
}
