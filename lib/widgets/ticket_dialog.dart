import 'dart:convert';
import 'package:flutter/material.dart';
import '../app_theme.dart';
import '../models/configuracion.dart';
import '../models/ticket_impresion.dart';
import '../services/dispositivos/impresora_service.dart';

export '../models/ticket_impresion.dart' show TicketImpresion, TicketLineaItem;

/// Diálogo modal que renderiza un ticket térmico real con el diseño y formato
/// establecido en [ConfiguracionNegocio], listo para previsualizar o enviar a imprimir.
///
/// La vista previa y la impresión usan la misma fuente de datos: [ticket] (H03).
class TicketDialog extends StatelessWidget {
  final ConfiguracionNegocio configuracion;
  final TicketImpresion ticket;

  TicketDialog({
    super.key,
    required this.configuracion,
    required String folio,
    required DateTime fecha,
    required String cajero,
    String? clienteNombre,
    String? clienteTelefono,
    required List<TicketLineaItem> lineas,
    required double total,
    double? subtotal,
    double? iva,
    List<Map<String, dynamic>> pagos = const [],
    bool esReimpresion = false,
  }) : ticket = TicketImpresion(
         folio: folio,
         fecha: fecha,
         cajero: cajero,
         clienteNombre: clienteNombre,
         clienteTelefono: clienteTelefono,
         lineas: lineas,
         total: total,
         subtotal: subtotal,
         iva: iva,
         pagos: pagos,
         esReimpresion: esReimpresion,
       );

  const TicketDialog.desdeTicket({
    super.key,
    required this.configuracion,
    required this.ticket,
  });

  String get folio => ticket.folio;
  DateTime get fecha => ticket.fecha;
  String get cajero => ticket.cajero;
  String? get clienteNombre => ticket.clienteNombre;
  String? get clienteTelefono => ticket.clienteTelefono;
  List<TicketLineaItem> get lineas => ticket.lineas;
  double get total => ticket.total;
  double? get subtotal => ticket.subtotal;
  double? get iva => ticket.iva;
  List<Map<String, dynamic>> get pagos => ticket.pagos;
  bool get esReimpresion => ticket.esReimpresion;

  /// Envía el ticket a la impresora configurada y avisa el resultado (H03).
  Future<void> _imprimir(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    try {
      await ImpresoraService.instance.imprimirTicket(ticket, configuracion);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Ticket $folio enviado a la impresora.'),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('No se pudo imprimir el ticket $folio: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  String _formatFecha(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year;
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $h:$min';
  }

  String _fm(double v) => '\$${v.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final conf = configuracion;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      title: Row(
        children: [
          const Icon(
            Icons.receipt_long_rounded,
            color: AppColors.ventasIcon,
            size: 22,
          ),
          const SizedBox(width: 8),
          Text(
            esReimpresion
                ? 'Reimpresión: Ticket $folio'
                : 'Ticket de Venta: $folio',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.pop(context),
            tooltip: 'Cerrar [ESC]',
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: SingleChildScrollView(
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Líneas de avance superior
                  for (int i = 0; i < conf.lineasSuperior; i++)
                    const Text(
                      ' ',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 8),
                    ),

                  // 2. Logotipo (si existe)
                  if (conf.logoBase64 != null &&
                      conf.logoBase64!.isNotEmpty) ...[
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.memory(
                          base64Decode(conf.logoBase64!),
                          height: 60,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // 3. Encabezado del negocio
                  Text(
                    conf.nombreNegocio.toUpperCase(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  if (conf.direccionNegocio != null &&
                      conf.direccionNegocio!.isNotEmpty)
                    Text(
                      conf.direccionNegocio!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  if (conf.telefonoNegocio != null &&
                      conf.telefonoNegocio!.isNotEmpty)
                    Text(
                      'Tel: ${conf.telefonoNegocio}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  if (conf.rfcNegocio != null && conf.rfcNegocio!.isNotEmpty)
                    Text(
                      'RFC: ${conf.rfcNegocio}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  if (conf.encabezadoExtra != null &&
                      conf.encabezadoExtra!.isNotEmpty)
                    Text(
                      conf.encabezadoExtra!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                      ),
                    ),

                  const SizedBox(height: 4),
                  const Text(
                    '================================',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),

                  // 4. Metadatos del ticket
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Ticket: $folio',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _formatFecha(fecha),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Cajero: $cajero',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                      if (esReimpresion)
                        const Text(
                          '[COPIA]',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                    ],
                  ),

                  // Datos del cliente si está habilitado
                  if (conf.imprimirDatosCliente &&
                      clienteNombre != null &&
                      clienteNombre!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Cliente: $clienteNombre',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (clienteTelefono != null && clienteTelefono!.isNotEmpty)
                      Text(
                        'Tel. Cliente: $clienteTelefono',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: Color(0xFF475569),
                        ),
                      ),
                  ],

                  const Text(
                    '--------------------------------',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),

                  // 5. Encabezado de columnas
                  Row(
                    children: [
                      const SizedBox(
                        width: 44,
                        child: Text(
                          'Cant.',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          'Descripción',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (conf.incluirPrecioUnitario)
                        const SizedBox(
                          width: 58,
                          child: Text(
                            'P. Unit',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      const SizedBox(
                        width: 60,
                        child: Text(
                          'Importe',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Text(
                    '--------------------------------',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),

                  // 6. Filas de productos
                  for (final item in lineas) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(
                            item.cantidad % 1 == 0
                                ? item.cantidad.toInt().toString()
                                : item.cantidad.toStringAsFixed(2),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            item.descripcion,
                            maxLines: conf.descripcionCompleta ? null : 1,
                            overflow: conf.descripcionCompleta
                                ? null
                                : TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                        if (conf.incluirPrecioUnitario)
                          SizedBox(
                            width: 58,
                            child: Text(
                              _fm(item.precioUnitario),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        SizedBox(
                          width: 60,
                          child: Text(
                            _fm(item.importe),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                  ],

                  const Text(
                    '================================',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),

                  // 7. Totales y desglose
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'No. de Artículos: ${lineas.length}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                      if (subtotal != null && (iva ?? 0) > 0)
                        Text(
                          'Subtotal: ${_fm(subtotal!)}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                  if (iva != null && iva! > 0)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'IVA:',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          _fm(iva!),
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'TOTAL:',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _fm(total),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),

                  // 8. Formas de pago y cambio
                  if (pagos.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    for (final p in pagos) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${TicketImpresion.nombrePago(p)}:',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                          Text(
                            _fm(ticket.montoPago(p)),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                      if (TicketImpresion.cambioPago(p) > 0)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Su Cambio:',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              _fm(TicketImpresion.cambioPago(p)),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ],

                  const SizedBox(height: 6),
                  const Text(
                    '--------------------------------',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),

                  // 9. Mensaje de pie de ticket
                  if (conf.mensajeTicket != null &&
                      conf.mensajeTicket!.isNotEmpty) ...[
                    Text(
                      conf.mensajeTicket!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  if (conf.pieTicketExtra != null &&
                      conf.pieTicketExtra!.isNotEmpty) ...[
                    Text(
                      conf.pieTicketExtra!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        color: Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],

                  // 10. Líneas de avance inferior
                  for (int i = 0; i < conf.lineasInferior; i++)
                    const Text(
                      ' ',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 8),
                    ),

                  // Corte visual del papel
                  const Center(
                    child: Text(
                      '- - - - - - [ CORTE DE PAPEL ] - - - - - -',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar [ESC]'),
        ),
        ElevatedButton.icon(
          onPressed: () => _imprimir(context),
          icon: const Icon(Icons.print_rounded, size: 18),
          label: const Text('Imprimir'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.ventasIcon,
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }
}
