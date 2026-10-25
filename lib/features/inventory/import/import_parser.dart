import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:xml/xml.dart';

import 'import_models.dart';

/// Thrown for files that cannot be read as a supported spreadsheet.
class ImportParseException implements Exception {
  const ImportParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

const int maxImportRows = 10000;
const int maxImportColumns = 200;

/// Parses a CSV or XLSX file into a header row and data rows.
///
/// [sheetIndex] is zero-based and only applies to workbooks. Passing `null`
/// selects the first worksheet. The returned table carries every worksheet name
/// so the screen can offer a sheet switcher.
Future<ImportTable> parseImportFile({
  required Uint8List bytes,
  required String fileName,
  int? sheetIndex,
}) async {
  final extension = _extensionOf(fileName);
  try {
    switch (extension) {
      case 'csv':
      case 'tsv':
      case 'txt':
        return _parseCsv(bytes, fileName);
      case 'xlsx':
        return _parseXlsx(bytes, fileName, sheetIndex: sheetIndex ?? 0);
      case 'xls':
        throw const ImportParseException(
          'Older .xls files are not supported. Open the file in Excel or '
          'Google Sheets and save it as .xlsx, then try again.',
        );
      default:
        throw const ImportParseException('Choose a CSV or Excel (.xlsx) file.');
    }
  } on ImportParseException {
    rethrow;
  } on FormatException catch (error) {
    throw ImportParseException('Could not read this file: ${error.message}');
  } catch (_) {
    throw const ImportParseException(
      'Could not read this file. Check that it is a valid CSV or .xlsx file.',
    );
  }
}

String _extensionOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return '';
  return fileName.substring(dot + 1).toLowerCase();
}

ImportTable _parseCsv(Uint8List bytes, String fileName) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  final rows = Csv(skipEmptyLines: false).decode(text);
  if (rows.isEmpty) {
    throw const ImportParseException('This file has no rows to import.');
  }

  final numbered = <({int number, List<String> values})>[];
  for (var i = 0; i < rows.length; i++) {
    final values = rows[i]
        .map((value) => value?.toString().trim() ?? '')
        .toList(growable: false);
    if (values.every((value) => value.isEmpty)) continue;
    numbered.add((number: i + 1, values: values));
  }
  return _buildTable(
    fileName: fileName,
    sheetName: 'CSV',
    sheetNames: const ['CSV'],
    rows: numbered,
  );
}

ImportTable _parseXlsx(
  Uint8List bytes,
  String fileName, {
  required int sheetIndex,
}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const ImportParseException(
      'This does not look like a valid .xlsx workbook.',
    );
  }

  final workbookFile = archive.findFile('xl/workbook.xml');
  if (workbookFile == null) {
    throw const ImportParseException('This workbook has no worksheets.');
  }

  final workbook = XmlDocument.parse(
    utf8.decode(workbookFile.readBytes() ?? const []),
  );
  final sheetElements = workbook.findAllElements('sheet').toList();
  if (sheetElements.isEmpty) {
    throw const ImportParseException('This workbook has no worksheets.');
  }

  final sheetNames = <String>[];
  final targets = <String?>[];
  for (var i = 0; i < sheetElements.length; i++) {
    final sheet = sheetElements[i];
    sheetNames.add(
      sheet.getAttribute('name')?.trim().isNotEmpty == true
          ? sheet.getAttribute('name')!.trim()
          : 'Sheet ${i + 1}',
    );
    targets.add(_sheetTarget(archive, sheet));
  }

  final selected = sheetIndex.clamp(0, sheetNames.length - 1);
  final target = targets[selected] ?? 'xl/worksheets/sheet${selected + 1}.xml';
  final sheetFile = archive.findFile(target);
  if (sheetFile == null) {
    throw const ImportParseException('That worksheet could not be opened.');
  }

  final sharedStrings = _sharedStrings(archive);
  final sheet = XmlDocument.parse(
    utf8.decode(sheetFile.readBytes() ?? const []),
  );

  final numbered = <({int number, List<String> values})>[];
  var fallbackRow = 0;
  for (final row in sheet.findAllElements('row')) {
    fallbackRow++;
    final rowNumber =
        int.tryParse(row.getAttribute('r')?.trim() ?? '') ?? fallbackRow;
    final cells = <int, String>{};
    var fallbackColumn = 0;
    for (final cell in row.findElements('c')) {
      final reference = cell.getAttribute('r');
      final column = reference == null
          ? fallbackColumn
          : _columnIndex(reference);
      fallbackColumn = column + 1;
      final value = _cellValue(cell, sharedStrings);
      if (value != null && value.trim().isNotEmpty) {
        cells[column] = value.trim();
      }
    }
    if (cells.isEmpty) continue;
    final width = cells.keys.reduce((a, b) => a > b ? a : b) + 1;
    final values = List<String>.filled(width, '');
    for (final entry in cells.entries) {
      values[entry.key] = entry.value;
    }
    numbered.add((number: rowNumber, values: values));
  }

  return _buildTable(
    fileName: fileName,
    sheetName: sheetNames[selected],
    sheetNames: sheetNames,
    rows: numbered,
  );
}

/// Resolves a workbook `<sheet>` to a zip entry path.
String? _sheetTarget(Archive archive, XmlElement sheet) {
  final relationshipId = sheet.getAttribute('r:id') ?? sheet.getAttribute('id');
  if (relationshipId == null) return null;

  final relsFile = archive.findFile('xl/_rels/workbook.xml.rels');
  if (relsFile == null) return null;
  final rels = XmlDocument.parse(utf8.decode(relsFile.readBytes() ?? const []));
  for (final relationship in rels.findAllElements('Relationship')) {
    if (relationship.getAttribute('Id') != relationshipId) continue;
    final target = relationship.getAttribute('Target');
    if (target == null) return null;
    if (target.startsWith('/')) return target.substring(1);
    if (target.startsWith('xl/')) return target;
    return 'xl/$target';
  }
  return null;
}

List<String> _sharedStrings(Archive archive) {
  final file = archive.findFile('xl/sharedStrings.xml');
  if (file == null) return const [];
  final document = XmlDocument.parse(utf8.decode(file.readBytes() ?? const []));
  return [
    for (final item in document.findAllElements('si'))
      item.findAllElements('t').map((node) => node.innerText).join(),
  ];
}

String? _cellValue(XmlElement cell, List<String> sharedStrings) {
  final type = cell.getAttribute('t');
  if (type == 'inlineStr') {
    final inlineElements = cell.findElements('is');
    if (inlineElements.isEmpty) return null;
    final inline = inlineElements.first;
    return inline.findAllElements('t').map((node) => node.innerText).join();
  }

  final valueElements = cell.findElements('v');
  final raw = valueElements.isEmpty ? null : valueElements.first.innerText;
  if (raw == null) return null;

  if (type == 's') {
    final index = int.tryParse(raw);
    if (index == null || index < 0 || index >= sharedStrings.length) {
      return null;
    }
    return sharedStrings[index];
  }
  if (type == 'b') return raw == '1' ? 'TRUE' : 'FALSE';
  if (type == 'e') return null;
  if (type == 'str') return raw;
  return _formatNumber(raw);
}

String _formatNumber(String raw) {
  final value = double.tryParse(raw);
  if (value == null) return raw;
  if (value == value.roundToDouble() && value.abs() < 1e15) {
    return value.toInt().toString();
  }
  return value
      .toStringAsFixed(6)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

/// Converts an `A1` reference into a zero-based column index.
int _columnIndex(String reference) {
  var index = 0;
  for (final code in reference.codeUnits) {
    if (code < 65 || code > 90) break;
    index = index * 26 + (code - 64);
  }
  return index - 1;
}

ImportTable _buildTable({
  required String fileName,
  required String sheetName,
  required List<String> sheetNames,
  required List<({int number, List<String> values})> rows,
}) {
  if (rows.isEmpty) {
    throw const ImportParseException('This file has no rows to import.');
  }

  final header = rows.first;
  var width = header.values.length;
  for (final row in rows.skip(1)) {
    if (row.values.length > width) width = row.values.length;
  }
  if (width == 0) {
    throw const ImportParseException('This file has no columns.');
  }
  if (width > maxImportColumns) {
    throw const ImportParseException(
      'This file has too many columns. Import at most '
      '$maxImportColumns columns at a time.',
    );
  }
  if (rows.length - 1 > maxImportRows) {
    throw const ImportParseException(
      'This file has too many rows. Import at most $maxImportRows rows at '
      'a time.',
    );
  }

  final usedNames = <String, int>{};
  final columns = <String>[];
  for (var i = 0; i < width; i++) {
    final raw = i < header.values.length ? header.values[i].trim() : '';
    final base = raw.isEmpty ? 'Column ${_columnLabel(i)}' : raw;
    final count = (usedNames[base] ?? 0) + 1;
    usedNames[base] = count;
    columns.add(count == 1 ? base : '$base ($count)');
  }

  final data = <ImportRow>[];
  for (final row in rows.skip(1)) {
    final values = List<String>.filled(width, '');
    for (var i = 0; i < row.values.length && i < width; i++) {
      values[i] = row.values[i];
    }
    data.add(ImportRow(number: row.number, values: values));
  }

  return ImportTable(
    fileName: fileName,
    sheetName: sheetName,
    sheetNames: sheetNames,
    columns: columns,
    rows: data,
    headerRowNumber: header.number,
  );
}

String _columnLabel(int index) {
  var value = index + 1;
  final buffer = StringBuffer();
  while (value > 0) {
    final remainder = (value - 1) % 26;
    buffer.writeCharCode(65 + remainder);
    value = (value - 1) ~/ 26;
  }
  return buffer.toString().split('').reversed.join();
}
