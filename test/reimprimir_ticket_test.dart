import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/configuracion.dart';
import 'package:abarrotes3m/services/dispositivos/impresora_service.dart';
import 'package:abarrotes3m/widgets/ticket_dialog.dart';

/// Pago tal como lo entrega PostgreSQL local: los `numeric` llegan como texto.
const _pagoLocal = <String, dynamic>{
  'id_pago_venta': 520,
  'monto': '50.00',
  'cambio': '26.00',
  'nombre_forma_pago': 'Efectivo',
};

ConfiguracionNegocio _conf() => ConfiguracionNegocio(
      idConfiguracion: 1,
      nombreNegocio: 'Abarrotes 3M',
      fechaRegistro: DateTime(2026),
      fechaActualizacion: DateTime(2026),
      uuidSync: 'c',
    );

TicketImpresion _ticket(List<Map<String, dynamic>> pagos) => TicketImpresion(
      folio: 'T-CAJA_01-000007',
      fecha: DateTime(2026, 12, 1, 18, 6),
      cajero: 'Admin',
      lineas: const [TicketLineaItem(cantidad: 1, descripcion: 'Coca 600', precioUnitario: 24, importe: 24)],
      total: 24,
      pagos: pagos,
      esReimpresion: true,
    );

void main() {
  group('Reimprimir último ticket con datos de PostgreSQL local', () {
    test('lee monto y cambio aunque vengan como texto', () {
      final t = _ticket(const [_pagoLocal]);
      expect(t.montoPago(_pagoLocal), 50.0);
      expect(TicketImpresion.cambioPago(_pagoLocal), 26.0);
      expect(TicketImpresion.nombrePago(_pagoLocal), 'Efectivo');
      expect(TicketImpresion.cambioPago(const {'monto': 24}), 0.0);
      expect(t.montoPago(const {'nombre_forma_pago': 'Tarjeta'}), 24.0, reason: 'sin monto usa el total');
    });

    test('normalizarPago deja los importes como número', () {
      final p = TicketImpresion.normalizarPago(Map<String, dynamic>.from(_pagoLocal));
      expect(p['monto'], 50.0);
      expect(p['cambio'], 26.0);
      expect(p['nombre_forma_pago'], 'Efectivo');
    });

    testWidgets('la vista previa se dibuja sin errores (antes la pantalla quedaba atorada)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TicketDialog.desdeTicket(configuracion: _conf(), ticket: _ticket(const [_pagoLocal]))),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('\$50.00'), findsOneWidget);
      expect(find.text('Su Cambio:'), findsOneWidget);
      expect(find.text('\$26.00'), findsOneWidget);
      expect(find.text('Cerrar [ESC]'), findsOneWidget);
    });

    test('el ticket térmico también acepta los importes como texto', () {
      final texto = ImpresoraService.componerTicket(_ticket(const [_pagoLocal]), _conf(), columnas: 48)
          .map((l) => l.texto)
          .join('\n');
      expect(texto, contains('\$50.00'));
      expect(texto, contains('\$26.00'));
    });
  });
}
