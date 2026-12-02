import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';

class ProductImportParser {
  static List<Map<String, dynamic>> parseFile(
    String fileName,
    List<int> bytes,
  ) {
    final extension = fileName.split('.').last.toLowerCase();
    final rows = switch (extension) {
      'xlsx' => _excelRows(bytes),
      'csv' || 'txt' => csv.decode(utf8.decode(bytes, allowMalformed: true)),
      _ => throw FormatException('Formato no compatible: .$extension'),
    };

    return parseRows(rows);
  }

  static List<Map<String, dynamic>> parseRows(List<List<dynamic>> rows) {
    if (rows.isEmpty) return [];

    final headers = rows.first.map(_normalizeHeader).toList();
    final records = <Map<String, dynamic>>[];

    for (final row in rows.skip(1)) {
      final values = <String, String>{};
      for (
        var index = 0;
        index < headers.length && index < row.length;
        index++
      ) {
        final header = headers[index];
        if (header.isNotEmpty) values[header] = _cellText(row[index]);
      }

      final code = values['codigo_barras']?.trim() ?? '';
      final description = values['descripcion']?.trim() ?? '';
      if (code.isEmpty || description.isEmpty) continue;

      records.add({
        'codigo_barras': code,
        'descripcion': description,
        'precio_costo': _numberText(values['precio_costo']),
        'precio_venta': _numberText(values['precio_venta']),
        'precio_mayoreo': _numberText(values['precio_mayoreo']),
        'existencia': _numberText(values['existencia']),
        'inventario_minimo': _numberText(values['inventario_minimo']),
        'inventario_maximo': _numberText(values['inventario_maximo']),
        'tipo_venta': _saleType(values['tipo_venta']),
        'usa_inventario': _tieneInventario(values['existencia']),
        'departamento': _departmentName(values['departamento']),
      });
    }

    return records;
  }

  static List<List<dynamic>> _excelRows(List<int> bytes) {
    final workbook = Excel.decodeBytes(_normalizeExcelPackage(bytes));
    final sheets = workbook.tables;
    if (sheets.isEmpty) {
      throw const FormatException('El archivo de Excel no contiene hojas.');
    }
    return sheets.values.first.rows
        .map((row) => row.map((cell) => cell?.value).toList())
        .toList();
  }

  static List<int> _normalizeExcelPackage(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final stylesFile = archive.findFile('xl/styles.xml');
    var changed = false;

    if (stylesFile != null) {
      final stylesXml = utf8.decode(stylesFile.content as List<int>);
      var removedFormats = 0;
      final normalizedXml = stylesXml.replaceAllMapped(
        RegExp(r'<numFmt\b([^>]*)/>', caseSensitive: false),
        (match) {
          final idMatch = RegExp(
            r'\bnumFmtId\s*=\s*"(\d+)"',
          ).firstMatch(match.group(1)!);
          final id = idMatch == null ? null : int.parse(idMatch.group(1)!);
          if (id != null && id < 164) {
            removedFormats++;
            return '';
          }
          return match.group(0)!;
        },
      );

      if (removedFormats > 0) {
        final correctedXml = normalizedXml.replaceAllMapped(
          RegExp(r'<numFmts\b([^>]*)>(.*?)</numFmts>', dotAll: true),
          (match) {
            final formats = match.group(2)!;
            final count = RegExp(
              r'<numFmt\b',
              caseSensitive: false,
            ).allMatches(formats).length;
            final attributes = match
                .group(1)!
                .replaceFirst(RegExp(r'\bcount\s*=\s*"\d+"'), 'count="$count"');
            return '<numFmts$attributes>$formats</numFmts>';
          },
        );

        final normalizedStyles = utf8.encode(correctedXml);
        archive.addFile(
          ArchiveFile(
            stylesFile.name,
            normalizedStyles.length,
            normalizedStyles,
          ),
        );
        changed = true;
      }
    }

    final relationshipsFile = archive.findFile('xl/_rels/workbook.xml.rels');
    if (relationshipsFile != null) {
      final relationshipsXml = utf8.decode(
        relationshipsFile.content as List<int>,
      );
      final normalizedRelationships = relationshipsXml.replaceAllMapped(
        RegExp(r'(Target\s*=\s*")/xl/'),
        (match) => '${match.group(1)}',
      );
      if (normalizedRelationships != relationshipsXml) {
        final content = utf8.encode(normalizedRelationships);
        archive.addFile(
          ArchiveFile(relationshipsFile.name, content.length, content),
        );
        changed = true;
      }
    }

    if (!changed) return bytes;
    final normalizedWorkbook = ZipEncoder().encode(archive);
    if (normalizedWorkbook == null) {
      throw const FormatException('No se pudo normalizar el archivo Excel.');
    }
    return normalizedWorkbook;
  }

  static String _cellText(dynamic value) {
    if (value == null) return '';
    if (value is TextCellValue) return value.value.toString().trim();
    if (value is IntCellValue) return value.value.toString();
    if (value is DoubleCellValue) return value.value.toString();
    if (value is FormulaCellValue) return value.formula;
    return value.toString().trim();
  }

  static String _normalizeHeader(dynamic value) {
    var header = _cellText(value).toLowerCase().replaceAll('\uFEFF', '');
    const replacements = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
    };
    replacements.forEach((from, to) => header = header.replaceAll(from, to));
    header = header.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

    return switch (header) {
      'codigo' ||
      'codigo barras' ||
      'codigo de barras' ||
      'barcode' => 'codigo_barras',
      'producto' || 'descripcion' || 'nombre' => 'descripcion',
      'p costo' || 'precio costo' || 'costo' => 'precio_costo',
      'p venta' || 'precio venta' || 'precio' => 'precio_venta',
      'p mayoreo' || 'precio mayoreo' || 'mayoreo' => 'precio_mayoreo',
      'departamento' || 'categoria' => 'departamento',
      'existencia' || 'stock' => 'existencia',
      'inv minimo' || 'inventario minimo' || 'minimo' => 'inventario_minimo',
      'inv maximo' || 'inventario maximo' || 'maximo' => 'inventario_maximo',
      'tipo de venta' || 'tipo venta' => 'tipo_venta',
      _ => '',
    };
  }

  static String _numberText(String? input) {
    var value = (input ?? '').trim();
    if (value.isEmpty || value == '-') return '0';
    value = value.replaceAll(RegExp(r'[$\s]'), '');

    if (value.contains(',') && value.contains('.')) {
      value = value.replaceAll(',', '');
    } else if (value.contains(',')) {
      final decimals = value.length - value.lastIndexOf(',') - 1;
      value = decimals <= 2
          ? value.replaceAll(',', '.')
          : value.replaceAll(',', '');
    }

    return double.tryParse(value)?.toString() ?? '0';
  }

  static String _saleType(String? input) {
    final type = (input ?? '').trim().toLowerCase();
    return type.contains('granel') || type == 'peso' || type == 'kg'
        ? 'Granel'
        : 'Unidad';
  }

  static bool _tieneInventario(String? input) {
    return input == null || input.trim() != '-';
  }

  static String _departmentName(String? input) {
    final name = (input ?? '').trim().replaceAll(RegExp(r'^-+|-+$'), '').trim();
    return name.isEmpty || name.toLowerCase() == 'sin departamento'
        ? 'Sin Departamento'
        : name;
  }
}
