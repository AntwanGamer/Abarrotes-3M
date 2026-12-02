
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/repositories/cortes_caja_repository.dart';
import 'package:abarrotes3m/services/ventana_service.dart';
import 'package:abarrotes3m/widgets/salida_turno.dart';

/// Abre [dialogo] desde un botón y guarda lo que devuelve.
Future<List<T?>> _abrir<T>(WidgetTester tester, Widget dialogo) async {
  final res = <T?>[];
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async => res.add(await showDialog<T>(context: context, builder: (_) => dialogo)),
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  return res;
}

String _texto(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  group('Arqueo al cerrar turno', () {
    test('faltante se registra como Salida con quien hizo el corte', () {
      final a = AjusteArqueo.calcular(
        efectivoEsperado: 1500,
        efectivoContado: 1450.5,
        idCorte: 12,
        realizadoPor: 'María Peña',
      )!;
      expect(a.tipoMovimiento, 'Salida');
      expect(a.monto, 49.5);
      expect(a.concepto, contains('Faltante'));
      expect(a.concepto, contains('#12'));
      expect(a.concepto, contains('María Peña'));
    });

    test('sobrante se registra como Entrada', () {
      final a = AjusteArqueo.calcular(
        efectivoEsperado: 1000,
        efectivoContado: 1020,
        idCorte: 3,
        realizadoPor: 'Juan',
      )!;
      expect(a.tipoMovimiento, 'Entrada');
      expect(a.monto, 20);
      expect(a.concepto, contains('Sobrante'));
    });

    test('sin diferencia no hay movimiento (tolera redondeo)', () {
      expect(
        AjusteArqueo.calcular(efectivoEsperado: 100.1 + 0.2, efectivoContado: 100.3, idCorte: 1, realizadoPor: 'x'),
        isNull,
      );
    });

    test('texto de la diferencia', () {
      expect(textoDiferencia(0), 'Exacto (\$0.00)');
      expect(textoDiferencia(20), '+ \$20.00 (Sobrante)');
      expect(textoDiferencia(-49.5), '- \$49.50 (Faltante)');
    });

    test('sin turno abierto no se pregunta nada', () async {
      CortesCajaRepository.instance.limpiarCorte();
      // No necesita un BuildContext montado: sale antes de mostrar diálogos.
      final ctx = _ContextoFalso();
      expect(await confirmarSalidaConTurno(ctx), isTrue);
    });
  });

  group('Diálogos', () {
    testWidgets('pregunta cerrar o continuar turno', (tester) async {
      for (final (boton, esperado) in [
        ('Cerrar turno', DecisionTurno.cerrar),
        ('Continuar turno', DecisionTurno.continuar),
        ('Cancelar [ESC]', DecisionTurno.cancelar),
      ]) {
        final res = await _abrir<DecisionTurno>(tester, const DialogoDecisionTurno(idCorte: 7));
        expect(find.text('¿Cerrar turno o continuar turno?'), findsOneWidget);
        await tester.tap(find.text(boton));
        await tester.pumpAndSettle();
        expect(res, [esperado]);
      }
    });

    testWidgets('arqueo: muestra esperado, calcula diferencia y devuelve lo contado', (tester) async {
      final res = await _abrir<double>(tester, const DialogoArqueo(idCorte: 7, efectivoEsperado: 1500));
      expect(_texto(tester, 'arqueo_esperado'), '\$1500.00');
      expect(_texto(tester, 'arqueo_diferencia'), '—');

      await tester.enterText(find.byType(TextField), '1450.50');
      await tester.pump();
      expect(_texto(tester, 'arqueo_diferencia'), '- \$49.50 (Faltante)');
      expect(find.textContaining('Salida de efectivo'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '1520');
      await tester.pump();
      expect(_texto(tester, 'arqueo_diferencia'), '+ \$20.00 (Sobrante)');
      expect(find.textContaining('Entrada de efectivo'), findsOneWidget);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(res, [1520.0]);
    });

    testWidgets('arqueo: Esc cancela y vacío no se acepta', (tester) async {
      final res = await _abrir<double>(tester, const DialogoArqueo(idCorte: 7, efectivoEsperado: 10));
      await tester.tap(find.text('Confirmar y Cerrar Turno'));
      await tester.pump();
      expect(find.text('Captura el efectivo que hay en caja.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(res, [null]);
    });
  });

  group('Ventana', () {
    test('detecta ventana minimizada, diminuta o fuera de pantalla', () {
      expect(VentanaService.ventanaUtilizable(const Rect.fromLTWH(100, 100, 1366, 768)), isTrue);
      expect(VentanaService.ventanaUtilizable(const Rect.fromLTWH(-32000, -32000, 160, 28)), isFalse);
      expect(VentanaService.ventanaUtilizable(const Rect.fromLTWH(0, 0, 0, 0)), isFalse);
    });
  });
}

/// Contexto mínimo para la ruta sin turno abierto (no se usa para mostrar nada).
class _ContextoFalso extends Fake implements BuildContext {}
