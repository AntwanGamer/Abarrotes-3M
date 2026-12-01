import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import 'package:win32/win32.dart';

import '../../models/configuracion.dart';
import '../../models/ticket_impresion.dart';
import 'config_dispositivos.dart';
import 'cp850.dart';

/// Error de impresión con un mensaje en español listo para mostrarse.
class ImpresoraException implements Exception {
  final String mensaje;
  const ImpresoraException(this.mensaje);
  @override
  String toString() => mensaje;
}

/// Una línea de texto del ticket ya acomodada a las columnas del papel.
class LineaTicket {
  final String texto;
  final PosAlign align;
  final bool negrita;
  final bool dobleAlto;

  const LineaTicket(
    this.texto, {
    this.align = PosAlign.left,
    this.negrita = false,
    this.dobleAlto = false,
  });
}

/// Impresora térmica ESC/POS a través de la cola de impresión de Windows (H03).
///
/// La parte que arma el ticket ([componerTicket], [generarTicket]) no usa
/// hardware y se prueba sin impresora; [enviarRaw] y [listarImpresoras] hablan
/// con Windows.
class ImpresoraService {
  ImpresoraService._();
  static final ImpresoraService instance = ImpresoraService._();

  /// Ancho máximo del logotipo en puntos (80 mm = 576, 58 mm = 384).
  static int puntosLogo(int anchoMm) => anchoMm <= 58 ? 384 : 576;

  /// Columnas de texto con la fuente A: 48 a 80 mm y 32 a 58 mm.
  static int columnasPara(int anchoMm) => anchoMm <= 58 ? 32 : 48;

  static PaperSize papelPara(int anchoMm) => anchoMm <= 58 ? PaperSize.mm58 : PaperSize.mm80;

  // ---------------------------------------------------------------------------
  // Composición del texto (sin hardware)
  // ---------------------------------------------------------------------------

  /// Acomoda el ticket en líneas de a lo más [columnas] caracteres, con las
  /// mismas reglas que la vista previa ([TicketDialog]).
  static List<LineaTicket> componerTicket(
    TicketImpresion t,
    ConfiguracionNegocio conf, {
    required int columnas,
  }) {
    final l = <LineaTicket>[];
    void centrado(String? s, {bool negrita = false, bool doble = false}) {
      if (s == null || s.trim().isEmpty) return;
      for (final linea in ajustar(s, columnas)) {
        l.add(LineaTicket(linea, align: PosAlign.center, negrita: negrita, dobleAlto: doble));
      }
    }

    // Encabezado del negocio
    centrado(conf.nombreNegocio.toUpperCase(), negrita: true, doble: true);
    centrado(conf.direccionNegocio);
    if ((conf.telefonoNegocio ?? '').trim().isNotEmpty) centrado('Tel: ${conf.telefonoNegocio}');
    if ((conf.rfcNegocio ?? '').trim().isNotEmpty) centrado('RFC: ${conf.rfcNegocio}');
    centrado(conf.encabezadoExtra);
    if (t.esReimpresion) centrado('*** REIMPRESIÓN - COPIA ***', negrita: true);
    l.add(LineaTicket('=' * columnas));

    // Metadatos
    l.add(LineaTicket(dosColumnas('Ticket: ${t.folio}', TicketImpresion.formatoFecha(t.fecha), columnas), negrita: true));
    l.add(LineaTicket(dosColumnas('Cajero: ${t.cajero}', t.esReimpresion ? '[COPIA]' : '', columnas)));
    if (conf.imprimirDatosCliente && (t.clienteNombre ?? '').isNotEmpty) {
      for (final s in ajustar('Cliente: ${t.clienteNombre}', columnas)) {
        l.add(LineaTicket(s));
      }
      if ((t.clienteTelefono ?? '').isNotEmpty) {
        for (final s in ajustar('Tel. Cliente: ${t.clienteTelefono}', columnas)) {
          l.add(LineaTicket(s));
        }
      }
    }
    l.add(LineaTicket('-' * columnas));

    // Partidas
    final anchoCant = columnas >= 48 ? 6 : 5;
    final anchoNum = columnas >= 48 ? 10 : 9;
    final anchoPu = conf.incluirPrecioUnitario ? anchoNum : 0;
    final anchoDesc = columnas - anchoCant - anchoPu - anchoNum;
    String fila(String cant, String desc, String pu, String imp) =>
        _ajustarAncho(cant, anchoCant) +
        _ajustarAncho(desc, anchoDesc) +
        (conf.incluirPrecioUnitario ? _ajustarAncho(pu, anchoPu, derecha: true) : '') +
        _ajustarAncho(imp, anchoNum, derecha: true);

    l.add(LineaTicket(fila('Cant.', 'Descripción', 'P. Unit', 'Importe'), negrita: true));
    l.add(LineaTicket('-' * columnas));
    for (final it in t.lineas) {
      final desc = conf.descripcionCompleta
          ? ajustar(it.descripcion, anchoDesc - 1)
          : [_recortar(it.descripcion, anchoDesc - 1)];
      l.add(LineaTicket(fila(
        TicketImpresion.formatoCantidad(it.cantidad),
        desc.first,
        TicketImpresion.formatoMoneda(it.precioUnitario),
        TicketImpresion.formatoMoneda(it.importe),
      )));
      for (final resto in desc.skip(1)) {
        l.add(LineaTicket(fila('', resto, '', '')));
      }
    }
    l.add(LineaTicket('=' * columnas));

    // Totales
    final iva = t.iva ?? 0;
    l.add(LineaTicket(dosColumnas(
      'No. de Artículos: ${t.lineas.length}',
      t.subtotal != null && iva > 0 ? 'Subtotal: ${TicketImpresion.formatoMoneda(t.subtotal!)}' : '',
      columnas,
    )));
    if (iva > 0) l.add(LineaTicket(dosColumnas('IVA:', TicketImpresion.formatoMoneda(iva), columnas)));
    l.add(LineaTicket(
      dosColumnas('TOTAL:', TicketImpresion.formatoMoneda(t.total), columnas),
      negrita: true,
      dobleAlto: true,
    ));

    // Formas de pago y cambio
    for (final p in t.pagos) {
      l.add(LineaTicket(dosColumnas(
        '${TicketImpresion.nombrePago(p)}:',
        TicketImpresion.formatoMoneda(t.montoPago(p)),
        columnas,
      )));
      final cambio = TicketImpresion.cambioPago(p);
      if (cambio > 0) {
        l.add(LineaTicket(
          dosColumnas('Su Cambio:', TicketImpresion.formatoMoneda(cambio), columnas),
          negrita: true,
        ));
      }
    }
    l.add(LineaTicket('-' * columnas));

    // Pie
    centrado(conf.mensajeTicket, negrita: true);
    centrado(conf.pieTicketExtra);
    return l;
  }

  /// Texto de la impresión de prueba: acentos, ñ, signos y una línea de [columnas] caracteres.
  static List<LineaTicket> componerPrueba({required int columnas, required String impresora}) {
    final regla = List.generate(columnas, (i) => ((i + 1) % 10).toString()).join();
    return [
      const LineaTicket('PRUEBA DE IMPRESIÓN', align: PosAlign.center, negrita: true, dobleAlto: true),
      LineaTicket(_recortar('Impresora: $impresora', columnas), align: PosAlign.center),
      LineaTicket('=' * columnas),
      const LineaTicket('Acentos: á é í ó ú  Á É Í Ó Ú'),
      const LineaTicket('Eñes: ñ Ñ   Signos: ¿ ¡ ü °'),
      const LineaTicket('Año, niño, café, ¿Cuánto? ¡Gracias!'),
      LineaTicket('Línea de $columnas columnas:'),
      LineaTicket(regla),
      LineaTicket('=' * columnas),
      LineaTicket(TicketImpresion.formatoFecha(DateTime.now()), align: PosAlign.center),
    ];
  }

  /// Parte [texto] en renglones de a lo más [ancho] caracteres, por palabras
  /// (corta palabras más largas que el renglón). Respeta saltos de línea.
  static List<String> ajustar(String texto, int ancho) {
    final res = <String>[];
    for (final parrafo in texto.replaceAll('\r', '').split('\n')) {
      var actual = '';
      for (var palabra in parrafo.split(RegExp(r'\s+')).where((p) => p.isNotEmpty)) {
        while (palabra.length > ancho) {
          if (actual.isNotEmpty) {
            res.add(actual);
            actual = '';
          }
          res.add(palabra.substring(0, ancho));
          palabra = palabra.substring(ancho);
        }
        if (actual.isEmpty) {
          actual = palabra;
        } else if (actual.length + 1 + palabra.length <= ancho) {
          actual = '$actual $palabra';
        } else {
          res.add(actual);
          actual = palabra;
        }
      }
      if (actual.isNotEmpty) res.add(actual);
    }
    return res.isEmpty ? [''] : res;
  }

  /// Texto a la izquierda y a la derecha en un renglón de [columnas]; si no
  /// caben, se recorta el de la izquierda.
  static String dosColumnas(String izq, String der, int columnas) {
    if (der.length >= columnas) return _recortar(der, columnas);
    final espacioIzq = columnas - der.length - (der.isEmpty ? 0 : 1);
    final i = _recortar(izq, espacioIzq);
    return i + ' ' * (columnas - i.length - der.length) + der;
  }

  static String _recortar(String s, int ancho) {
    final limpio = s.replaceAll(RegExp(r'[\r\n\t]+'), ' ');
    if (ancho <= 0) return '';
    return limpio.length <= ancho ? limpio : limpio.substring(0, ancho);
  }

  static String _ajustarAncho(String s, int ancho, {bool derecha = false}) {
    final r = _recortar(s, ancho);
    return derecha ? r.padLeft(ancho) : r.padRight(ancho);
  }

  // ---------------------------------------------------------------------------
  // Bytes ESC/POS (sin hardware)
  // ---------------------------------------------------------------------------

  Future<Generator> _generador(int anchoMm) async {
    final perfil = await CapabilityProfile.load();
    return Generator(papelPara(anchoMm), perfil, codec: const Cp850Codec());
  }

  List<int> _emitir(Generator g, List<LineaTicket> lineas) {
    final bytes = <int>[];
    for (final ln in lineas) {
      bytes.addAll(g.text(
        ln.texto,
        styles: PosStyles(
          align: ln.align,
          bold: ln.negrita,
          height: ln.dobleAlto ? PosTextSize.size2 : PosTextSize.size1,
          codeTable: 'CP850',
        ),
      ));
    }
    return bytes;
  }

  /// Logotipo en blanco y negro escalado al ancho del papel; `null` si no hay o falla.
  static img.Image? prepararLogo(String? logoBase64, int anchoMm) {
    if (logoBase64 == null || logoBase64.trim().isEmpty) return null;
    try {
      final datos = base64Decode(logoBase64.trim());
      var logo = img.decodeImage(datos);
      if (logo == null) return null;
      final maximo = puntosLogo(anchoMm);
      if (logo.width > maximo) logo = img.copyResize(logo, width: maximo);
      // Fondo blanco para que las zonas transparentes no salgan negras.
      final fondo = img.Image(width: logo.width, height: logo.height);
      img.fill(fondo, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(fondo, logo);
      return img.grayscale(fondo);
    } catch (_) {
      return null;
    }
  }

  /// Bytes ESC/POS del ticket: avance superior, logotipo, encabezado, partidas,
  /// totales, pagos, mensaje, pie, avance inferior y corte.
  Future<List<int>> generarTicket(
    TicketImpresion datos,
    ConfiguracionNegocio conf, {
    required int anchoMm,
  }) async {
    final g = await _generador(anchoMm);
    final bytes = <int>[];
    bytes.addAll(g.reset());
    bytes.addAll(g.setGlobalCodeTable('CP850'));
    if (conf.lineasSuperior > 0) bytes.addAll(g.feed(conf.lineasSuperior));
    final logo = prepararLogo(conf.logoBase64, anchoMm);
    if (logo != null) {
      try {
        bytes.addAll(g.imageRaster(logo));
      } catch (_) {
        // Si el logotipo falla, el ticket se imprime sin él.
      }
    }
    bytes.addAll(_emitir(g, componerTicket(datos, conf, columnas: columnasPara(anchoMm))));
    if (conf.lineasInferior > 0) bytes.addAll(g.feed(conf.lineasInferior));
    bytes.addAll(g.cut());
    return bytes;
  }

  /// Bytes de la impresión de prueba de Configuración > Impresora.
  Future<List<int>> generarTicketPrueba({required int anchoMm, required String impresora}) async {
    final g = await _generador(anchoMm);
    return [
      ...g.reset(),
      ...g.setGlobalCodeTable('CP850'),
      ..._emitir(g, componerPrueba(columnas: columnasPara(anchoMm), impresora: impresora)),
      ...g.cut(),
    ];
  }

  // ---------------------------------------------------------------------------
  // Windows (hardware)
  // ---------------------------------------------------------------------------

  /// Nombres de las impresoras instaladas en Windows (locales y de red).
  List<String> listarImpresoras() {
    if (!Platform.isWindows) return const [];
    return using((arena) {
      final flags = PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS;
      final necesarios = arena<Uint32>();
      final cuantos = arena<Uint32>();
      EnumPrinters(flags, null, 4, null, 0, necesarios, cuantos);
      if (necesarios.value == 0) return <String>[];
      final buffer = arena<Uint8>(necesarios.value);
      final r = EnumPrinters(flags, null, 4, buffer, necesarios.value, necesarios, cuantos);
      if (!r.value) return <String>[];
      final info = buffer.cast<PRINTER_INFO_4>();
      return [
        for (var i = 0; i < cuantos.value; i++) info[i].pPrinterName.toDartString(),
      ];
    });
  }

  /// Envía [bytes] tal cual (modo `RAW`) a la impresora de Windows [nombreImpresora].
  Future<void> enviarRaw(String nombreImpresora, List<int> bytes) async {
    final nombre = nombreImpresora.trim();
    if (!Platform.isWindows) {
      throw const ImpresoraException('La impresión sólo está disponible en Windows.');
    }
    if (nombre.isEmpty) {
      throw const ImpresoraException(
          'No hay impresora configurada. Elíjala en Configuración > Impresora de Tickets.');
    }
    using((arena) {
      final ph = arena<Pointer>();
      final abierta = OpenPrinter(arena.pcwstr(nombre), ph, null);
      if (!abierta.value) {
        throw ImpresoraException(
            'No se encontró la impresora "$nombre" en Windows (error ${abierta.error}).');
      }
      final h = PRINTER_HANDLE(ph.value);
      try {
        final doc = arena<DOC_INFO_1>();
        doc.ref
          ..pDocName = PWSTR(arena.pcwstr('Ticket Abarrotes 3M'))
          ..pOutputFile = PWSTR(nullptr)
          ..pDatatype = PWSTR(arena.pcwstr('RAW'));
        if (StartDocPrinter(h, 1, doc) == 0) {
          throw ImpresoraException(
              'Windows no aceptó el trabajo de impresión en "$nombre" (error ${GetLastError()}).');
        }
        try {
          if (!StartPagePrinter(h)) {
            throw ImpresoraException('No se pudo iniciar la página en "$nombre" (error ${GetLastError()}).');
          }
          try {
            final buf = arena<Uint8>(bytes.length);
            buf.asTypedList(bytes.length).setAll(0, bytes);
            final escritos = arena<Uint32>();
            final ok = WritePrinter(h, buf, bytes.length, escritos);
            if (!ok || escritos.value != bytes.length) {
              throw ImpresoraException(
                  'No se pudo enviar el ticket a "$nombre" (error ${GetLastError()}). '
                  'Revise que esté encendida y conectada.');
            }
          } finally {
            EndPagePrinter(h);
          }
        } finally {
          EndDocPrinter(h);
        }
      } finally {
        ClosePrinter(h);
      }
    });
  }

  /// Imprime [datos] en la impresora configurada.
  Future<void> imprimirTicket(TicketImpresion datos, ConfiguracionNegocio conf) async {
    final cfg = await ConfigDispositivos.cargar();
    final bytes = await generarTicket(datos, conf, anchoMm: cfg.anchoMm);
    await enviarRaw(cfg.impresoraNombre, Uint8List.fromList(bytes));
  }
}
