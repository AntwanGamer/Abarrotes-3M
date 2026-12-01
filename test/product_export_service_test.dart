import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/models/producto.dart';
import 'package:abarrotes3m/repositories/productos_repository.dart';
import 'package:abarrotes3m/services/product_export_service.dart';

void main() {
  test('exports the Eleventa headers and product values', () {
    final now = DateTime(2026, 11, 30);
    final productos = [
      ProductoConDepartamento(
        producto: Producto(
          idProducto: 1,
          codigoBarras: 'COCA600',
          descripcion: 'Coca De 600ml',
          idDepartamento: 1,
          precioCosto: 20,
          precioVenta: 26,
          precioMayoreo: 0,
          usaInventario: false,
          existencia: 0,
          inventarioMinimo: 0,
          inventarioMaximo: 0,
          fechaRegistro: now,
          fechaActualizacion: now,
          uuidSync: 'coca-uuid',
        ),
        nombreDepartamento: 'Sin Departamento',
      ),
      ProductoConDepartamento(
        producto: Producto(
          idProducto: 2,
          codigoBarras: 'FRIJOLBARRIL',
          descripcion: 'Frijol a granel',
          idDepartamento: 2,
          tipoVenta: 'Granel',
          precioCosto: 30,
          precioVenta: 39,
          precioMayoreo: 0,
          existencia: 34.2,
          inventarioMinimo: 10,
          inventarioMaximo: 0,
          fechaRegistro: now,
          fechaActualizacion: now,
          uuidSync: 'frijol-uuid',
        ),
        nombreDepartamento: 'barril frijol',
      ),
    ];

    final bytes = ProductExportService.generarExcel(productos);
    final rows = Excel.decodeBytes(bytes).tables.values.first.rows;
    final header = rows.first
        .map((cell) => (cell?.value as TextCellValue).value.toString())
        .toList();
    final firstProduct = rows[1].map((cell) => cell?.value.toString()).toList();
    final secondProduct = rows[2]
        .map((cell) => cell?.value.toString())
        .toList();

    expect(header, [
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
    ]);
    expect(firstProduct, containsAll(['0', 'COCA600', 'Coca De 600ml']));
    expect(firstProduct, contains('\$20.00'));
    expect(firstProduct, contains('- Sin Departamento -'));
    expect(firstProduct, contains('-'));
    expect(firstProduct, contains('UNIDAD'));
    expect(
      secondProduct,
      containsAll(['1', 'FRIJOLBARRIL', '34.200', 'GRANEL']),
    );
    expect(secondProduct, contains('\$30.00'));
    expect(secondProduct, contains('barril frijol'));
  });
}
