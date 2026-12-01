/// Formato del folio de venta por terminal (H06): `T-<TERMINAL_ID>-000001`.
///
/// El consecutivo es propio de cada terminal, así que dos cajas con
/// `TERMINAL_ID` distinto nunca generan el mismo folio (`folio_ticket` es UNIQUE).
/// Los folios del formato anterior (`T-000123`) no coinciden con ningún
/// prefijo nuevo y no se modifican.
class FolioVenta {
  FolioVenta._();

  /// Dígitos mínimos del consecutivo (se rellena con ceros a la izquierda).
  static const int digitos = 6;

  /// Llave del candado `pg_advisory_xact_lock` que serializa el cálculo del folio.
  static const int llaveCandado = 330106;

  /// Largo de la columna `tbl_ventas.folio_ticket` (VARCHAR(20)).
  static const int largoColumna = 20;

  /// Caracteres máximos de la terminal en el folio: 20 − `T-` − `-` − 6 dígitos.
  static const int largoMaximoTerminal = largoColumna - 3 - digitos;

  /// Normaliza el `TERMINAL_ID` para usarlo en el folio: mayúsculas y sólo
  /// `A-Z`, `0-9`, `_` y `-` (cualquier otro carácter pasa a `_`), recortado a
  /// [largoMaximoTerminal] caracteres para que el folio quepa en la columna.
  /// Por eso cada `TERMINAL_ID` debe ser distinto en sus primeros 11 caracteres.
  static String terminalNormalizada(String terminalId) {
    var t = terminalId.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_\-]'), '_');
    if (t.length > largoMaximoTerminal) t = t.substring(0, largoMaximoTerminal);
    return t.isEmpty ? 'CAJA' : t;
  }

  /// Prefijo de los folios de la terminal, por ejemplo `T-CAJA_01-`.
  static String prefijo(String terminalId) => 'T-${terminalNormalizada(terminalId)}-';

  /// Expresión regular (sintaxis POSIX de PostgreSQL y de Dart) que sólo
  /// acepta folios de esta terminal con el formato nuevo.
  static String patron(String terminalId) =>
      '^${prefijo(terminalId)}[0-9]+\$';

  /// Folio con el consecutivo [numero].
  static String formatear(String terminalId, int numero) =>
      '${prefijo(terminalId)}${numero.toString().padLeft(digitos, '0')}';

  /// Consecutivo de [folio] si pertenece a [terminalId] con el formato nuevo;
  /// `null` en otro caso (otra terminal o formato anterior).
  static int? consecutivo(String folio, String terminalId) {
    if (!RegExp(patron(terminalId)).hasMatch(folio)) return null;
    return int.tryParse(folio.substring(prefijo(terminalId).length));
  }

  /// Siguiente consecutivo a partir de una lista de folios cualquiera.
  static int siguiente(Iterable<String> folios, String terminalId) {
    var max = 0;
    for (final f in folios) {
      final n = consecutivo(f, terminalId);
      if (n != null && n > max) max = n;
    }
    return max + 1;
  }
}
