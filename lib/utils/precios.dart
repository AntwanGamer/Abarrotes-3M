// Cálculos de precio de venta y ganancia del formulario de Productos (F3).

/// Ganancia que se propone al dar de alta un producto.
const double gananciaPorDefecto = 20.0;

/// Texto con que inicia el campo Ganancia (%).
const String gananciaPorDefectoTexto = '20.00';

/// Convierte texto capturado (punto o coma decimal) a número; `null` si no es válido.
double? leerNumero(String texto) => double.tryParse(texto.trim().replaceAll(',', '.'));

/// `precioVenta = precioCosto * (1 + ganancia / 100)`.
double calcularPrecioVenta(double precioCosto, double ganancia) =>
    precioCosto * (1 + (ganancia / 100));

/// `ganancia = (precioVenta - precioCosto) / precioCosto * 100`; `null` si el costo no es mayor a 0.
double? calcularGanancia(double precioCosto, double precioVenta) =>
    precioCosto > 0 ? ((precioVenta - precioCosto) / precioCosto) * 100 : null;

/// Precio de venta (texto con 2 decimales) a partir de los textos de costo y
/// ganancia. Si la ganancia está vacía o no es válida usa [gananciaPorDefecto].
/// `null` si el costo no es válido (no se toca el precio de venta).
String? precioVentaDesdeTextos(String costo, String ganancia) {
  final c = leerNumero(costo);
  if (c == null || c < 0) return null;
  final g = leerNumero(ganancia) ?? gananciaPorDefecto;
  return calcularPrecioVenta(c, g).toStringAsFixed(2);
}

/// Ganancia (texto con 2 decimales) a partir de los textos de costo y venta;
/// `null` si el costo no es mayor a 0 o la venta no es válida.
String? gananciaDesdeTextos(String costo, String venta) {
  final c = leerNumero(costo);
  final v = leerNumero(venta);
  if (c == null || v == null) return null;
  return calcularGanancia(c, v)?.toStringAsFixed(2);
}
