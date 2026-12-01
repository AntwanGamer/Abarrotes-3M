import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:abarrotes3m/models/configuracion.dart';
import 'package:abarrotes3m/models/ticket_impresion.dart';
import 'package:abarrotes3m/services/dispositivos/bascula_service.dart';
import 'package:abarrotes3m/services/dispositivos/cajon_service.dart';
import 'package:abarrotes3m/services/dispositivos/config_dispositivos.dart';
import 'package:abarrotes3m/services/dispositivos/cp850.dart';
import 'package:abarrotes3m/services/dispositivos/impresora_service.dart';

ConfiguracionNegocio _conf({
  bool precioUnitario = true,
  bool descripcionCompleta = false,
  bool datosCliente = true,
}) =>
    ConfiguracionNegocio(
      idConfiguracion: 1,
      nombreNegocio: 'Abarrotes 3M Ñandú',
      direccionNegocio: 'Calle Niños Héroes #123, Colonia Centro, Hermosillo, Sonora, México',
      telefonoNegocio: '662-000-0000',
      rfcNegocio: 'XAXX010101000',
      encabezadoExtra: '¡Bienvenido!',
      mensajeTicket: '¡Gracias por su compra! Vuelva pronto, le esperamos con gusto.',
      pieTicketExtra: 'Este ticket no es un comprobante fiscal.',
      lineasSuperior: 2,
      lineasInferior: 3,
      incluirPrecioUnitario: precioUnitario,
      descripcionCompleta: descripcionCompleta,
      imprimirDatosCliente: datosCliente,
      fechaRegistro: DateTime(2026, 1, 1),
      fechaActualizacion: DateTime(2026, 1, 1),
      uuidSync: 'conf',
    );

TicketImpresion _ticket({bool reimpresion = false}) => TicketImpresion(
      folio: 'T-CAJA_01-000123',
      fecha: DateTime(2026, 12, 1, 18, 5),
      cajero: 'María Peña',
      clienteNombre: 'Público General',
      clienteTelefono: '662-111-2222',
      lineas: const [
        TicketLineaItem(cantidad: 2, descripcion: 'Refresco de cola 600 ml', precioUnitario: 18.5, importe: 37),
        TicketLineaItem(
          cantidad: 0.45,
          descripcion: 'Jamón de pavo rebanado extra fino marca muy larga para probar el recorte',
          precioUnitario: 189.9,
          importe: 85.46,
        ),
        TicketLineaItem(cantidad: 1, descripcion: 'Piña', precioUnitario: 0.99, importe: 0.99),
      ],
      total: 123.45,
      subtotal: 106.42,
      iva: 17.03,
      pagos: const [
        {'nombre_forma_pago': 'Efectivo', 'monto': 200.0, 'cambio': 76.55},
      ],
      esReimpresion: reimpresion,
    );

bool _contiene(List<int> bytes, List<int> sub) {
  for (var i = 0; i + sub.length <= bytes.length; i++) {
    var ok = true;
    for (var j = 0; j < sub.length; j++) {
      if (bytes[i + j] != sub[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('H03 báscula: interpretarRespuesta', () {
    test('formatos válidos', () {
      expect(BasculaService.interpretarRespuesta('  0.450 kg\r\n'), closeTo(0.450, 1e-9));
      expect(BasculaService.interpretarRespuesta('0,450KG'), closeTo(0.450, 1e-9));
      expect(BasculaService.interpretarRespuesta('1.250\r\n'), closeTo(1.250, 1e-9));
      expect(BasculaService.interpretarRespuesta('1.000 KG'), closeTo(1.0, 1e-9));
      expect(BasculaService.interpretarRespuesta('ST,GS,+0.450kg\r\n'), closeTo(0.450, 1e-9));
    });

    test('convierte gramos y libras a kg', () {
      expect(BasculaService.interpretarRespuesta('450 g'), closeTo(0.450, 1e-9));
      expect(BasculaService.interpretarRespuesta('1.00 lb'), closeTo(0.45359237, 1e-9));
    });

    test('vacío, basura, inestable o sobrecarga devuelven null', () {
      expect(BasculaService.interpretarRespuesta(''), isNull);
      expect(BasculaService.interpretarRespuesta('\r\n'), isNull);
      expect(BasculaService.interpretarRespuesta('basura'), isNull);
      expect(BasculaService.interpretarRespuesta('US,GS,+0.450kg'), isNull);
      expect(BasculaService.interpretarRespuesta(' OL '), isNull);
      expect(BasculaService.interpretarRespuesta('-0.010 kg'), isNull);
      expect(BasculaService.interpretarRespuesta('?0.450 kg'), isNull);
    });
  });

  group('H03 cajón', () {
    test('bytesAperturaCajon es exactamente 1B 70 00 19 FA', () {
      expect(CajonService.bytesAperturaCajon(), [0x1B, 0x70, 0x00, 0x19, 0xFA]);
    });

    test('regla de apertura automática al cobrar', () {
      const rj11 = ConfigDispositivos.disparoViaImpresora;
      expect(ConfigDispositivos.debeAbrirCajon(huboEfectivo: true, cajonAuto: true, disparo: rj11), isTrue);
      expect(ConfigDispositivos.debeAbrirCajon(huboEfectivo: false, cajonAuto: true, disparo: rj11), isFalse);
      expect(ConfigDispositivos.debeAbrirCajon(huboEfectivo: true, cajonAuto: false, disparo: rj11), isFalse);
      expect(ConfigDispositivos.debeAbrirCajon(huboEfectivo: true, cajonAuto: true, disparo: 'Puerto Serial'), isFalse);
    });

    test('ancho de papel desde la configuración', () {
      expect(ConfigDispositivos.anchoDesdeTexto('58 mm'), 58);
      expect(ConfigDispositivos.anchoDesdeTexto('80 mm'), 80);
      expect(ConfigDispositivos.anchoDesdeTexto(null), 80);
    });
  });

  group('H03 CP850', () {
    test('acentos, ñ y signos en su código CP850', () {
      expect(Cp850Codec.codificar('ñÑáéíóú¿¡'), [0xA4, 0xA5, 0xA0, 0x82, 0xA1, 0xA2, 0xA3, 0xA8, 0xAD]);
      expect(Cp850Codec.codificar('ABC 123'), ascii.encode('ABC 123'));
      expect(Cp850Codec.codificar('€'), [0x3F]);
      expect(Cp850Codec.decodificar(Cp850Codec.codificar('Año ¿Cuánto?')), 'Año ¿Cuánto?');
    });
  });

  group('H03 ticket ESC/POS', () {
    test('ninguna línea pasa de 48 columnas a 80 mm ni de 32 a 58 mm', () {
      for (final conf in [
        _conf(),
        _conf(precioUnitario: false),
        _conf(descripcionCompleta: true),
      ]) {
        for (final reimp in [false, true]) {
          for (final cols in [48, 32]) {
            final lineas = ImpresoraService.componerTicket(_ticket(reimpresion: reimp), conf, columnas: cols);
            for (final l in lineas) {
              expect(l.texto.length, lessThanOrEqualTo(cols), reason: '"${l.texto}"');
            }
          }
        }
      }
    });

    test('incluye datos del negocio, partidas, totales, pagos, cambio y pie', () {
      final texto = ImpresoraService.componerTicket(_ticket(), _conf(), columnas: 48).map((l) => l.texto).join('\n');
      for (final esperado in [
        'ABARROTES 3M ÑANDÚ',
        'Tel: 662-000-0000',
        'RFC: XAXX010101000',
        'Ticket: T-CAJA_01-000123',
        '01/12/2026 18:05',
        'Cajero: María Peña',
        'Cliente: Público General',
        'Refresco de cola',
        '\$18.50',
        'TOTAL:',
        '\$123.45',
        'Efectivo:',
        'Su Cambio:',
        '\$76.55',
        '¡Gracias por su compra!',
        'no es un comprobante fiscal.',
      ]) {
        expect(texto, contains(esperado));
      }
      expect(texto, isNot(contains('COPIA')));
    });

    test('la reimpresión lleva la leyenda de copia', () {
      final texto = ImpresoraService.componerTicket(_ticket(reimpresion: true), _conf(), columnas: 48)
          .map((l) => l.texto)
          .join('\n');
      expect(texto, contains('REIMPRESIÓN - COPIA'));
      expect(texto, contains('[COPIA]'));
    });

    test('descripción completa en varios renglones o recortada', () {
      final completa = ImpresoraService.componerTicket(_ticket(), _conf(descripcionCompleta: true), columnas: 48)
          .map((l) => l.texto)
          .join('\n');
      expect(completa, contains('recorte'));
      final recortada = ImpresoraService.componerTicket(_ticket(), _conf(), columnas: 48)
          .map((l) => l.texto)
          .join('\n');
      expect(recortada, isNot(contains('recorte')));
    });

    test('los bytes contienen folio y total y terminan con el corte', () async {
      final bytes = await ImpresoraService.instance.generarTicket(_ticket(), _conf(), anchoMm: 80);
      expect(_contiene(bytes, ascii.encode('T-CAJA_01-000123')), isTrue);
      expect(_contiene(bytes, ascii.encode('\$123.45')), isTrue);
      // ESC t 2: tabla CP850
      expect(_contiene(bytes, [0x1B, 0x74, Cp850Codec.tablaEscPos]), isTrue);
      // "ñ" de "Peña" codificada en CP850
      expect(_contiene(bytes, [0x50, 0x65, 0xA4, 0x61]), isTrue);
      // GS V 0: corte total al final
      expect(bytes.sublist(bytes.length - 3), [0x1D, 0x56, 0x30]);
    });

    test('un logotipo inválido no impide imprimir', () async {
      final conf = ConfiguracionNegocio(
        idConfiguracion: 1,
        nombreNegocio: 'X',
        logoBase64: 'no-es-una-imagen',
        fechaRegistro: DateTime(2026),
        fechaActualizacion: DateTime(2026),
        uuidSync: 'x',
      );
      expect(ImpresoraService.prepararLogo(conf.logoBase64, 80), isNull);
      final bytes = await ImpresoraService.instance.generarTicket(_ticket(), conf, anchoMm: 80);
      expect(bytes.sublist(bytes.length - 3), [0x1D, 0x56, 0x30]);
    });

    test('un logotipo válido se escala al papel y se imprime como imagen raster', () async {
      final png = img.Image(width: 800, height: 100, numChannels: 4); // transparente y más ancho que el papel
      img.fillRect(png, x1: 0, y1: 0, x2: 399, y2: 99, color: img.ColorRgba8(0, 0, 0, 255));
      final b64 = base64Encode(img.encodePng(png));
      final logo = ImpresoraService.prepararLogo(b64, 80)!;
      expect(logo.width, 576);
      expect(ImpresoraService.prepararLogo(b64, 58)!.width, 384);

      final conf = ConfiguracionNegocio(
        idConfiguracion: 1,
        nombreNegocio: 'X',
        logoBase64: b64,
        fechaRegistro: DateTime(2026),
        fechaActualizacion: DateTime(2026),
        uuidSync: 'x',
      );
      final bytes = await ImpresoraService.instance.generarTicket(_ticket(), conf, anchoMm: 80);
      expect(_contiene(bytes, [0x1D, 0x76, 0x30]), isTrue, reason: 'GS v 0 (imagen raster)');
      expect(bytes.sublist(bytes.length - 3), [0x1D, 0x56, 0x30]);
    });

    test('la impresión de prueba trae acentos, ñ, una línea de 48 y corte', () async {
      final lineas = ImpresoraService.componerPrueba(columnas: 48, impresora: 'EC-PM-80250');
      expect(lineas.any((l) => l.texto.length == 48 && RegExp(r'^\d+$').hasMatch(l.texto)), isTrue);
      expect(lineas.every((l) => l.texto.length <= 48), isTrue);
      final bytes = await ImpresoraService.instance.generarTicketPrueba(anchoMm: 80, impresora: 'EC-PM-80250');
      expect(_contiene(bytes, Cp850Codec.codificar('ñ Ñ')), isTrue);
      expect(_contiene(bytes, Cp850Codec.codificar('á é í ó ú')), isTrue);
      expect(_contiene(bytes, Cp850Codec.codificar('¿ ¡')), isTrue);
      expect(bytes.sublist(bytes.length - 3), [0x1D, 0x56, 0x30]);
    });
  });
}
