/// Manejo de la marca `last_pull_timestamp` del PULL (H11).
///
/// Las columnas de tiempo del esquema son `timestamp without time zone` con la
/// hora local de la caja, así que la marca se guarda y se compara en ese mismo
/// formato: hora local sin zona, `yyyy-MM-ddTHH:mm:ss.SSS` (sin `Z`).
class MarcaPull {
  MarcaPull._();

  /// Clave en `SharedPreferences`.
  static const String clave = 'last_pull_timestamp';

  /// Margen que se resta a la marca al consultar, para no perder cambios
  /// escritos mientras corría el ciclo anterior. Repetir filas es inofensivo
  /// porque el PULL hace `INSERT … ON CONFLICT (uuid_sync) DO UPDATE`.
  static const Duration margen = Duration(minutes: 2);

  /// Valor usado cuando nunca se ha hecho un PULL.
  static const String inicial = '1970-01-01T00:00:00.000';

  /// Bandera de la descarga completa de recuperación. Mientras no esté en
  /// `true`, el PULL baja todo desde [inicial] para recuperar filas que la
  /// marca anterior (en UTC, antes de H11) dejó fuera. Se marca al terminar
  /// un ciclo completo sin errores.
  static const String claveRecuperacion = 'pull_recuperacion_completa_v1';

  /// Marca con la que se consulta: [inicial] si falta la recuperación; si no,
  /// la guardada menos el margen ([paraConsulta]).
  static String paraConsultaConRecuperacion(String? guardada, {required bool recuperacionHecha}) =>
      recuperacionHecha ? paraConsulta(guardada) : inicial;

  /// Formatea [fecha] en hora local sin zona: `yyyy-MM-ddTHH:mm:ss.SSS`.
  static String formatear(DateTime fecha) {
    final f = fecha.isUtc ? fecha.toLocal() : fecha;
    String dos(int n) => n.toString().padLeft(2, '0');
    final anio = f.year.toString().padLeft(4, '0');
    final ms = f.millisecond.toString().padLeft(3, '0');
    return '$anio-${dos(f.month)}-${dos(f.day)}T'
        '${dos(f.hour)}:${dos(f.minute)}:${dos(f.second)}.$ms';
  }

  /// Interpreta el valor guardado. Un valor viejo en UTC (con `Z` o con
  /// desfase) se convierte a hora local. Devuelve `null` si falta o es inválido.
  static DateTime? leer(String? valor) {
    if (valor == null || valor.trim().isEmpty) return null;
    final fecha = DateTime.tryParse(valor.trim());
    if (fecha == null) return null;
    return fecha.isUtc ? fecha.toLocal() : fecha;
  }

  /// `true` si el valor guardado está en el formato anterior (UTC) y debe
  /// reescribirse una vez en hora local.
  static bool esFormatoAnterior(String? valor) {
    final fecha = valor == null ? null : DateTime.tryParse(valor.trim());
    return fecha != null && fecha.isUtc;
  }

  /// Valor a usar en `.gt(columna, …)`: la marca guardada menos [margen].
  static String paraConsulta(String? guardada) {
    final fecha = leer(guardada);
    if (fecha == null) return inicial;
    return formatear(fecha.subtract(margen));
  }

  /// Marca a guardar al terminar un ciclo completo: el instante tomado
  /// **antes** de empezar las descargas, o la fecha de la fila omitida más
  /// antigua (filas con FK sin resolver, H09) si es anterior, para reintentarla.
  static String paraGuardar(DateTime inicioCiclo, {DateTime? omitidaMasAntigua}) {
    var marca = inicioCiclo;
    if (omitidaMasAntigua != null && omitidaMasAntigua.isBefore(marca)) {
      // Restar 1 ms porque la consulta usa `>` (estrictamente mayor).
      marca = omitidaMasAntigua.subtract(const Duration(milliseconds: 1));
    }
    return formatear(marca);
  }
}
