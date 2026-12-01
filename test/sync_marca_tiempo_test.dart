import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/sync_marca_tiempo.dart';

void main() {
  group('H11 MarcaPull', () {
    test('formatea en hora local sin zona con milisegundos', () {
      final f = MarcaPull.formatear(DateTime(2026, 3, 5, 7, 8, 9, 45));
      expect(f, '2026-03-05T07:08:09.045');
      expect(f.endsWith('Z'), isFalse);
    });

    test('una fecha UTC se formatea convertida a hora local', () {
      final utc = DateTime.utc(2026, 12, 1, 20, 0, 0);
      expect(MarcaPull.formatear(utc), MarcaPull.formatear(utc.toLocal()));
    });

    test('sin marca guardada consulta desde el inicio', () {
      expect(MarcaPull.paraConsulta(null), MarcaPull.inicial);
      expect(MarcaPull.paraConsulta(''), MarcaPull.inicial);
      expect(MarcaPull.paraConsulta('basura'), MarcaPull.inicial);
    });

    test('al consultar resta el margen de 2 minutos', () {
      expect(
        MarcaPull.paraConsulta('2026-12-01T10:00:00.000'),
        '2026-12-01T09:58:00.000',
      );
    });

    test('detecta y convierte el formato anterior en UTC', () {
      const viejo = '2026-12-01T17:00:00.000Z';
      expect(MarcaPull.esFormatoAnterior(viejo), isTrue);
      expect(MarcaPull.esFormatoAnterior('2026-12-01T10:00:00.000'), isFalse);
      expect(MarcaPull.esFormatoAnterior(null), isFalse);

      final local = MarcaPull.leer(viejo)!;
      expect(local.isUtc, isFalse);
      expect(local, DateTime.utc(2026, 12, 1, 17).toLocal());
    });

    test('guarda el inicio del ciclo cuando no hay filas omitidas', () {
      final inicio = DateTime(2026, 12, 1, 10, 0, 0);
      expect(MarcaPull.paraGuardar(inicio), '2026-12-01T10:00:00.000');
    });

    test('guarda la fila omitida más antigua si es anterior al inicio', () {
      final inicio = DateTime(2026, 12, 1, 10, 0, 0);
      final omitida = DateTime(2026, 12, 1, 9, 30, 0);
      expect(
        MarcaPull.paraGuardar(inicio, omitidaMasAntigua: omitida),
        '2026-12-01T09:29:59.999',
      );
    });

    test('ignora la fila omitida si es posterior al inicio', () {
      final inicio = DateTime(2026, 12, 1, 10, 0, 0);
      final omitida = DateTime(2026, 12, 1, 10, 5, 0);
      expect(
        MarcaPull.paraGuardar(inicio, omitidaMasAntigua: omitida),
        '2026-12-01T10:00:00.000',
      );
    });

    test('sin la recuperación hecha se descarga todo desde el inicio', () {
      expect(
        MarcaPull.paraConsultaConRecuperacion('2026-12-01T10:00:00.000', recuperacionHecha: false),
        MarcaPull.inicial,
      );
      expect(
        MarcaPull.paraConsultaConRecuperacion('2026-12-01T10:00:00.000', recuperacionHecha: true),
        '2026-12-01T09:58:00.000',
      );
    });

    test('la marca guardada se puede volver a leer sin cambios', () {
      final inicio = DateTime(2026, 12, 1, 23, 59, 59, 999);
      final guardada = MarcaPull.paraGuardar(inicio);
      expect(MarcaPull.leer(guardada), inicio);
    });
  });
}
