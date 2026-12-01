import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../repositories/productos_repository.dart';

class ProductExportService {
  static const _headers = [
    'index',
    'Código',
    'Producto',
    'P. Costo',
    'P. Venta',
    'P. Mayoreo',
    'Departamento',
    'Existencia',
    'Inv. Mínimo',
    'Inv. Máximo',
    'Tipo de Venta',
  ];

  static Uint8List generarExcel(List<ProductoConDepartamento> productos) {
    final workbook = Excel.createExcel();
    final sheet = workbook.tables.values.first;
    sheet.appendRow(_headers.map(TextCellValue.new).toList());

    for (var index = 0; index < productos.length; index++) {
      final item = productos[index];
      final producto = item.producto;
      final tieneInventario = producto.usaInventario;

      sheet.appendRow([
        IntCellValue(index),
        TextCellValue(producto.codigoBarras),
        TextCellValue(producto.descripcion),
        TextCellValue(_precio(producto.precioCosto)),
        TextCellValue(_precio(producto.precioVenta)),
        TextCellValue(_precio(producto.precioMayoreo ?? 0)),
        TextCellValue(_departamento(item.nombreDepartamento)),
        TextCellValue(tieneInventario ? _cantidad(producto.existencia) : '-'),
        TextCellValue(
          tieneInventario ? _cantidad(producto.inventarioMinimo) : '-',
        ),
        TextCellValue(
          tieneInventario ? _cantidad(producto.inventarioMaximo) : '-',
        ),
        TextCellValue(producto.seVendeAGranel ? 'GRANEL' : 'UNIDAD'),
      ]);
    }

    final bytes = workbook.encode();
    if (bytes == null) {
      throw StateError('No se pudo generar el archivo de Excel.');
    }
    return Uint8List.fromList(bytes);
  }

  static String _precio(double value) => '\$${value.toStringAsFixed(2)}';

  static String _cantidad(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(3);

  static String _departamento(String nombre) {
    final departamento = nombre.trim();
    if (departamento.isEmpty ||
        departamento.toLowerCase() == 'sin departamento') {
      return '- Sin Departamento -';
    }
    return departamento;
  }
}
