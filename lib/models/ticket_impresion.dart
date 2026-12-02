import 'helpers.dart';
import 'venta.dart';
import 'venta_detalle.dart';

/// Partida de un ticket (vista previa e impresión).
class TicketLineaItem {
  final double cantidad;
  final String descripcion;
  final double precioUnitario;
  final double importe;

  const TicketLineaItem({
    required this.cantidad,
    required this.descripcion,
    required this.precioUnitario,
    required this.importe,
  });
}

/// Datos de un ticket de venta (H03).
///
/// Es la fuente común de la vista previa ([TicketDialog]) y de la impresión
/// térmica ([ImpresoraService.generarTicket]), para que ambas muestren lo mismo.
class TicketImpresion {
  final String folio;
  final DateTime fecha;
  final String cajero;
  final String? clienteNombre;
  final String? clienteTelefono;
  final List<TicketLineaItem> lineas;
  final double total;
  final double? subtotal;
  final double? iva;

  /// Formas de pago: mapas con `nombre_forma_pago` (o `metodo`), `monto` y `cambio`.
  final List<Map<String, dynamic>> pagos;
  final bool esReimpresion;

  const TicketImpresion({
    required this.folio,
    required this.fecha,
    required this.cajero,
    this.clienteNombre,
    this.clienteTelefono,
    required this.lineas,
    required this.total,
    this.subtotal,
    this.iva,
    this.pagos = const [],
    this.esReimpresion = false,
  });

  /// Construye el ticket a partir de `VentasRepository.obtenerUltimaVentaCompletada()`.
  factory TicketImpresion.desdeVentaCompleta(
    Map<String, dynamic> datos, {
    bool esReimpresion = false,
  }) {
    final venta = datos['venta'] as Venta;
    final detalles = datos['detalles'] as List<VentaDetalle>;
    // En modo local PostgreSQL entrega `monto` y `cambio` (numeric) como
    // texto ("24.00"); se normalizan a número para la vista previa y la impresión.
    final pagos = (datos['pagos'] as List?)
            ?.map((p) => normalizarPago(Map<String, dynamic>.from(p as Map)))
            .toList() ??
        <Map<String, dynamic>>[];
    return TicketImpresion(
      folio: venta.folioTicket,
      fecha: venta.fechaVenta,
      cajero: (datos['usuario_nombre'] ?? 'Cajero').toString(),
      clienteNombre: (datos['cliente_nombre'] ?? 'Público General').toString(),
      clienteTelefono: datos['cliente_telefono']?.toString(),
      lineas: detalles
          .map((d) => TicketLineaItem(
                cantidad: d.cantidad,
                descripcion: d.descripcionProducto,
                precioUnitario: d.precioUnitario,
                importe: d.importe,
              ))
          .toList(),
      total: venta.total,
      subtotal: venta.subtotal,
      iva: venta.iva,
      pagos: pagos,
      esReimpresion: esReimpresion,
    );
  }

  /// Copia de [p] con `monto` y `cambio` como `double` y el nombre de la forma
  /// de pago como texto, vengan como número, texto o bytes de PostgreSQL.
  static Map<String, dynamic> normalizarPago(Map<String, dynamic> p) => {
        ...p,
        if (p['monto'] != null) 'monto': parseDecimal(p['monto']),
        'cambio': parseDecimal(p['cambio']),
        if (p['nombre_forma_pago'] != null) 'nombre_forma_pago': parsePgString(p['nombre_forma_pago']),
      };

  /// Nombre visible de una forma de pago.
  static String nombrePago(Map<String, dynamic> p) {
    final v = p['nombre_forma_pago'] ?? p['metodo'];
    return v == null ? 'Pago' : parsePgString(v, defaultValue: 'Pago');
  }

  /// Monto de una forma de pago ([total] si no viene). Acepta número, texto
  /// o bytes de PostgreSQL (antes un `as num` sobre "24.00" tronaba el ticket).
  double montoPago(Map<String, dynamic> p) => p['monto'] == null ? total : parseDecimal(p['monto']);

  /// Cambio de una forma de pago (0 si no viene).
  static double cambioPago(Map<String, dynamic> p) => parseDecimal(p['cambio']);

  /// Cantidad como la muestra el ticket: entera sin decimales, a granel con 2.
  static String formatoCantidad(double c) =>
      c % 1 == 0 ? c.toInt().toString() : c.toStringAsFixed(2);

  /// Importe con signo de pesos y 2 decimales.
  static String formatoMoneda(double v) => '\$${v.toStringAsFixed(2)}';

  /// Fecha `dd/MM/yyyy HH:mm`.
  static String formatoFecha(DateTime dt) {
    String dos(int n) => n.toString().padLeft(2, '0');
    return '${dos(dt.day)}/${dos(dt.month)}/${dt.year} ${dos(dt.hour)}:${dos(dt.minute)}';
  }
}
