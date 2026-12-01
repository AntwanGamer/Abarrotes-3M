import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_libserialport/flutter_libserialport.dart';

import 'config_dispositivos.dart';

/// Error de báscula con un mensaje en español listo para mostrarse.
class BasculaException implements Exception {
  final String mensaje;
  const BasculaException(this.mensaje);
  @override
  String toString() => mensaje;
}

/// Báscula Torrey L-PCR por puerto serial (USB-serial, COMx) (H03).
///
/// Protocolo: 8N1 a la velocidad configurada; se envía `P` (0x50) y la báscula
/// responde una línea como `  0.450 kg\r\n`. El formato exacto debe confirmarse
/// con la báscula conectada, por eso [interpretarRespuesta] es tolerante.
class BasculaService {
  BasculaService._();
  static final BasculaService instance = BasculaService._();

  /// Comando de lectura de peso.
  static const int comandoPeso = 0x50; // 'P'

  /// Tiempo máximo de espera de la respuesta.
  static const Duration limiteLectura = Duration(milliseconds: 1500);

  static const double _gramosPorKg = 1000;
  static const double _kgPorLibra = 0.45359237;

  /// Palabras o marcas que indican peso inestable, sobrecarga o error.
  static final RegExp _indicadorInvalido = RegExp(
    r'(OL|OVER|OVERLOAD|SOBRECARGA|ERR|ERROR|UNSTABLE|INESTABLE|MOTION|\?|---|\^\^)',
  );

  /// Peso en kg contenido en [texto], o `null` si no trae un número o trae un
  /// indicador de peso inestable o sobrecarga.
  ///
  /// Acepta espacios al inicio, coma o punto decimal, unidad `kg`/`KG` o
  /// ausente (se asume kg), `\r\n` al final, y convierte `g` y `lb` a kg.
  /// También acepta prefijos de estado como `ST,GS,` (estable); `US,`
  /// (inestable) devuelve `null`.
  static double? interpretarRespuesta(String texto) {
    final t = texto.replaceAll(RegExp(r'[\x00-\x1F]'), ' ').trim().toUpperCase();
    if (t.isEmpty) return null;
    if (t.startsWith('US') || t.startsWith('M ') || _indicadorInvalido.hasMatch(t)) return null;

    final m = RegExp(r'([+-]?)\s*(\d+(?:[.,]\d+)?)\s*(KG|LBS?|G)?\b').firstMatch(t);
    if (m == null) return null;
    if (m.group(1) == '-') return null; // peso negativo (tara/vacío): no es una lectura válida
    final valor = double.tryParse(m.group(2)!.replaceAll(',', '.'));
    if (valor == null) return null;

    switch (m.group(3)) {
      case 'G':
        return valor / _gramosPorKg;
      case 'LB':
      case 'LBS':
        return valor * _kgPorLibra;
      default:
        return valor;
    }
  }

  /// Puertos COM disponibles.
  List<String> listarPuertos() {
    if (!Platform.isWindows) return const [];
    try {
      return SerialPort.availablePorts;
    } catch (_) {
      return const [];
    }
  }

  /// Lee el peso actual. Usa [puerto] y [baud] o, si faltan, los de la
  /// configuración. Abre el puerto, limpia la entrada, envía `P`, lee hasta
  /// `\n` o hasta 1.5 s y **siempre** cierra el puerto (no lo deja abierto
  /// entre lecturas). Lanza [BasculaException] si no se puede abrir el puerto.
  Future<double?> leerPeso({String? puerto, int? baud}) async {
    final cfg = await ConfigDispositivos.cargar();
    final p = puerto ?? cfg.basculaPuerto;
    final b = baud ?? cfg.basculaBaud;
    // En otro isolate para no congelar la pantalla mientras espera la respuesta.
    final respuesta = await Isolate.run(() => _leerSincrono(p, b));
    return interpretarRespuesta(respuesta);
  }

  static String _leerSincrono(String nombrePuerto, int baud) {
    final port = SerialPort(nombrePuerto);
    SerialPortConfig? config;
    try {
      if (!port.openReadWrite()) {
        throw BasculaException(
            'No se pudo abrir $nombrePuerto (${SerialPort.lastError?.message ?? 'puerto ocupado o inexistente'}).');
      }
      config = SerialPortConfig()
        ..baudRate = baud
        ..bits = 8
        ..parity = SerialPortParity.none
        ..stopBits = 1
        ..setFlowControl(SerialPortFlowControl.none);
      port.config = config;
      port.flush(SerialPortBuffer.input);
      port.write(Uint8List.fromList([comandoPeso]), timeout: 200);

      final recibidos = <int>[];
      final fin = DateTime.now().add(limiteLectura);
      while (DateTime.now().isBefore(fin)) {
        final restante = fin.difference(DateTime.now()).inMilliseconds;
        if (restante <= 0) break;
        final chunk = port.read(1, timeout: restante);
        if (chunk.isEmpty) break;
        recibidos.addAll(chunk);
        if (chunk.last == 0x0A) break; // '\n'
      }
      return String.fromCharCodes(recibidos);
    } finally {
      try {
        port.close();
      } catch (_) {}
      config?.dispose();
      port.dispose();
    }
  }
}
