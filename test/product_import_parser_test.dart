import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/product_import_parser.dart';

void main() {
  test('maps the Eleventa Excel column names and numeric values', () {
    final workbook = Excel.createExcel();
    final sheet = workbook.tables.values.first;
    sheet.appendRow([
      TextCellValue('index'),
      TextCellValue('Código'),
      TextCellValue('Producto'),
      TextCellValue('P. Costo'),
      TextCellValue('P. Venta'),
      TextCellValue('P. Mayoreo'),
      TextCellValue('Departamento'),
      TextCellValue('Existencia'),
      TextCellValue('Inv. Mínimo'),
      TextCellValue('Inv. Máximo'),
      TextCellValue('Tipo de Venta'),
    ]);
    sheet.appendRow([
      IntCellValue(0),
      TextCellValue('FRIJOLBARRIL'),
      TextCellValue('Frijol a granel'),
      DoubleCellValue(30),
      DoubleCellValue(39),
      DoubleCellValue(0),
      TextCellValue('barril frijol'),
      DoubleCellValue(34.2),
      IntCellValue(10),
      IntCellValue(0),
      TextCellValue('GRANEL'),
    ]);

    final records = ProductImportParser.parseFile(
      'eleventa.xlsx',
      workbook.encode()!,
    );

    expect(records, hasLength(1));
    expect(records.single, {
      'codigo_barras': 'FRIJOLBARRIL',
      'descripcion': 'Frijol a granel',
      'precio_costo': '30.0',
      'precio_venta': '39.0',
      'precio_mayoreo': '0.0',
      'existencia': '34.2',
      'inventario_minimo': '10.0',
      'inventario_maximo': '0.0',
      'tipo_venta': 'Granel',
      'usa_inventario': true,
      'departamento': 'barril frijol',
    });
  });

// Esto es solo para probar que el parser si pueda leer los archivos xlsx
// en especial a como lo hace eleventa con ruta absoluta en el archivo de relaciones de la hoja de calculo
  test('reads XLSX files with package-absolute worksheet relationships', () {
    final workbook = Excel.createExcel();
    final sheet = workbook.tables.values.first;
    sheet.appendRow([
      TextCellValue('Código'),
      TextCellValue('Producto'),
      TextCellValue('Existencia'),
    ]);
    sheet.appendRow([
      TextCellValue('ABC-4'),
      TextCellValue('Producto sin inventario'),
      TextCellValue('-'),
    ]);

    final archive = ZipDecoder().decodeBytes(workbook.encode()!);
    final relationshipsFile = archive.findFile(
      'xl/_rels/workbook.xml.rels',
    )!;
    final relationshipsXml = utf8
        .decode(
          relationshipsFile.content as List<int>,
        )
        .replaceFirst(
          'Target="worksheets/sheet1.xml"',
          'Target="/xl/worksheets/sheet1.xml"',
        );
    final content = utf8.encode(relationshipsXml);
    archive.addFile(
      ArchiveFile(relationshipsFile.name, content.length, content),
    );

    final records = ProductImportParser.parseFile(
      'productos.xlsx',
      ZipEncoder().encode(archive)!,
    );

    expect(records, hasLength(1));
    expect(records.single['codigo_barras'], 'ABC-4');
    expect(records.single['existencia'], '0');
    expect(records.single['usa_inventario'], false);
  });

  test('reads XLSX files that declare built-in number formats as custom', () {
    final workbook = Excel.createExcel();
    final sheet = workbook.tables.values.first;
    sheet.appendRow([
      TextCellValue('Código'),
      TextCellValue('Producto'),
      TextCellValue('Departamento'),
    ]);
    sheet.appendRow([
      TextCellValue('ELEVENTA-1'),
      TextCellValue('Producto compatible'),
      TextCellValue('Bebidas'),
    ]);
    final original = workbook.encode()!;
    final archive = ZipDecoder().decodeBytes(original);
    final stylesFile = archive.findFile('xl/styles.xml')!;
    final stylesXml = utf8.decode(stylesFile.content as List<int>);
    final malformedXml = stylesXml.replaceFirst(
      '</styleSheet>',
      '<numFmts count="1"><numFmt numFmtId="5" formatCode="0.00"/></numFmts></styleSheet>',
    );
    final malformedStyles = utf8.encode(malformedXml);
    archive.addFile(
      ArchiveFile(stylesFile.name, malformedStyles.length, malformedStyles),
    );
    final malformedWorkbook = ZipEncoder().encode(archive)!;

    final records = ProductImportParser.parseFile(
      'eleventa.xlsx',
      malformedWorkbook,
    );

    expect(records, hasLength(1));
    expect(records.single['codigo_barras'], 'ELEVENTA-1');
    expect(records.single['departamento'], 'Bebidas');
  });

  test('accepts CSV aliases and treats missing departments as unassigned', () {
    const csv =
        'codigo,producto,costo,precio,departamento,stock\n'
        'ABC-1,Producto de prueba,"\$1,250.00",26,-,5';

    final records = ProductImportParser.parseFile(
      'productos.csv',
      utf8.encode(csv),
    );

    expect(records, hasLength(1));
    expect(records.single['codigo_barras'], 'ABC-1');
    expect(records.single['precio_costo'], '1250.0');
    expect(records.single['precio_venta'], '26.0');
    expect(records.single['departamento'], 'Sin Departamento');
    expect(records.single['existencia'], '5.0');
    expect(records.single['usa_inventario'], true);
  });

  test('normalizes the Eleventa unassigned department label', () {
    const csv =
        'Código,Producto,Departamento\nABC-2,Producto sin departamento,- Sin Departamento -';

    final records = ProductImportParser.parseFile(
      'productos.csv',
      utf8.encode(csv),
    );

    expect(records.single['departamento'], 'Sin Departamento');
    expect(records.single['usa_inventario'], true);
  });

  test('marks products with a dash in Existencia as not inventory-tracked', () {
    const csv = 'Código,Producto,Existencia\nABC-3,Producto sin inventario,-';

    final records = ProductImportParser.parseFile(
      'productos.csv',
      utf8.encode(csv),
    );

    expect(records.single['existencia'], '0');
    expect(records.single['usa_inventario'], false);
  });
}
