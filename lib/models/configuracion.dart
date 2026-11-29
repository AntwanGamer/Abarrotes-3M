import 'helpers.dart';

/// Modelo de datos para [tbl_configuracion].
class ConfiguracionNegocio {
  final int idConfiguracion;
  final String nombreNegocio;
  final String? direccionNegocio;
  final String? telefonoNegocio;
  final String? rfcNegocio;
  final String? encabezadoExtra;
  final String? mensajeTicket;
  final String? pieTicketExtra;
  final String? logoBase64;
  final int lineasSuperior;
  final int lineasInferior;
  final bool incluirPrecioUnitario;
  final bool descripcionCompleta;
  final bool imprimirDatosCliente;
  final bool imprimirTicket;
  final DateTime fechaRegistro;
  final DateTime fechaActualizacion;
  final String uuidSync;
  final bool sincronizado;
  final String? terminalOrigen;

  const ConfiguracionNegocio({
    required this.idConfiguracion,
    required this.nombreNegocio,
    this.direccionNegocio,
    this.telefonoNegocio,
    this.rfcNegocio,
    this.encabezadoExtra,
    this.mensajeTicket,
    this.pieTicketExtra,
    this.logoBase64,
    this.lineasSuperior = 2,
    this.lineasInferior = 5,
    this.incluirPrecioUnitario = true,
    this.descripcionCompleta = false,
    this.imprimirDatosCliente = false,
    this.imprimirTicket = true,
    required this.fechaRegistro,
    required this.fechaActualizacion,
    required this.uuidSync,
    this.sincronizado = false,
    this.terminalOrigen,
  });

  factory ConfiguracionNegocio.fromMap(Map<String, dynamic> map) {
    return ConfiguracionNegocio(
      idConfiguracion: parseIntSafe(map['id_configuracion']),
      nombreNegocio: parsePgString(map['nombre_negocio'], defaultValue: 'Abarrotes 3M'),
      direccionNegocio: parsePgNullableString(map['direccion_negocio']),
      telefonoNegocio: parsePgNullableString(map['telefono_negocio']),
      rfcNegocio: parsePgNullableString(map['rfc_negocio']),
      encabezadoExtra: parsePgNullableString(map['encabezado_extra']),
      mensajeTicket: parsePgNullableString(map['mensaje_ticket']),
      pieTicketExtra: parsePgNullableString(map['pie_ticket_extra']),
      logoBase64: parsePgNullableString(map['logo_base64']),
      lineasSuperior: map['lineas_superior'] != null ? parseIntSafe(map['lineas_superior']) : 2,
      lineasInferior: map['lineas_inferior'] != null ? parseIntSafe(map['lineas_inferior']) : 5,
      incluirPrecioUnitario: map['incluir_precio_unitario'] != null ? parseBool(map['incluir_precio_unitario']) : true,
      descripcionCompleta: parseBool(map['descripcion_completa']),
      imprimirDatosCliente: parseBool(map['imprimir_datos_cliente']),
      imprimirTicket: map['imprimir_ticket'] != null ? parseBool(map['imprimir_ticket']) : true,
      fechaRegistro: parseDateTime(map['fecha_registro']),
      fechaActualizacion: parseDateTime(map['fecha_actualizacion']),
      uuidSync: parsePgString(map['uuid_sync']),
      sincronizado: parseBool(map['sincronizado']),
      terminalOrigen: parsePgNullableString(map['terminal_origen']),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id_configuracion': idConfiguracion,
      'nombre_negocio': nombreNegocio,
      'direccion_negocio': direccionNegocio,
      'telefono_negocio': telefonoNegocio,
      'rfc_negocio': rfcNegocio,
      'encabezado_extra': encabezadoExtra,
      'mensaje_ticket': mensajeTicket,
      'pie_ticket_extra': pieTicketExtra,
      'logo_base64': logoBase64,
      'lineas_superior': lineasSuperior,
      'lineas_inferior': lineasInferior,
      'incluir_precio_unitario': incluirPrecioUnitario,
      'descripcion_completa': descripcionCompleta,
      'imprimir_datos_cliente': imprimirDatosCliente,
      'imprimir_ticket': imprimirTicket,
      'fecha_registro': fechaRegistro.toIso8601String(),
      'fecha_actualizacion': fechaActualizacion.toIso8601String(),
      'uuid_sync': uuidSync,
      'sincronizado': sincronizado,
      'terminal_origen': terminalOrigen,
    };
  }
}
