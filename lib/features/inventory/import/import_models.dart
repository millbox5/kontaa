import '../../../domain/enums.dart';
import '../../../domain/models/inventory.dart';

/// A field in the app that an imported column can be wired to.
enum ImportField {
  name(
    key: 'name',
    label: 'Item name',
    hint: 'The name shown in the register',
    required: true,
    synonyms: ['itemname', 'productname', 'item', 'product', 'name'],
  ),
  code(
    key: 'code',
    label: 'Item code',
    hint: 'Leave blank to generate one',
    synonyms: ['itemcode', 'code', 'sku', 'stockcode'],
  ),
  category(
    key: 'category',
    label: 'Category',
    hint: 'Can create categories that do not exist',
    synonyms: [
      'category',
      'categoryname',
      'itemcategory',
      'group',
      'itemgroup',
    ],
  ),
  unit(
    key: 'unit',
    label: 'Unit of measure',
    hint: 'Piece, box, ream, litre, kilogram…',
    synonyms: ['unit', 'uom', 'unitofmeasure', 'measure', 'unittype', 'units'],
  ),
  barcode(
    key: 'barcode',
    label: 'Barcode',
    hint: 'Optional',
    synonyms: ['barcode', 'barcodeno', 'ean', 'upc'],
  ),
  supplier(
    key: 'supplier',
    label: 'Preferred supplier',
    hint: 'Matched by name or code',
    synonyms: ['supplier', 'suppliername', 'vendor', 'preferredsupplier'],
  ),
  reorderLevel(
    key: 'reorder_level',
    label: 'Reorder level',
    hint: 'Flag stock at or below this quantity',
    synonyms: [
      'reorderlevel',
      'reorderpoint',
      'minimum',
      'min',
      'minlevel',
      'minstock',
    ],
  ),
  reorderQuantity(
    key: 'reorder_quantity',
    label: 'Reorder quantity',
    hint: 'Suggested quantity to order',
    synonyms: [
      'reorderquantity',
      'reorderqty',
      'orderquantity',
      'orderqty',
      'maxlevel',
      'maxstock',
    ],
  ),
  unitCost(
    key: 'unit_cost',
    label: 'Unit cost',
    hint: 'Last known cost per unit',
    synonyms: [
      'unitcost',
      'cost',
      'price',
      'unitprice',
      'purchaseprice',
      'buyingprice',
    ],
  ),
  description(
    key: 'description',
    label: 'Description',
    hint: 'Optional notes about the item',
    synonyms: [
      'description',
      'itemdescription',
      'details',
      'notes',
      'note',
      'remarks',
    ],
  ),
  openingQuantity(
    key: 'opening_quantity',
    label: 'Opening quantity',
    hint: 'Creates a receipt in the chosen store',
    synonyms: [
      'openingquantity',
      'openingstock',
      'openingbalance',
      'quantity',
      'qty',
      'stock',
      'onhand',
      'balance',
    ],
  );

  const ImportField({
    required this.key,
    required this.label,
    required this.hint,
    this.required = false,
    required this.synonyms,
  });

  final String key;
  final String label;
  final String hint;
  final bool required;
  final List<String> synonyms;

  static ImportField? tryFromKey(String key) {
    for (final field in values) {
      if (field.key == key) return field;
    }
    return null;
  }

  static String normalise(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}

/// One row from a CSV or worksheet, keeping the original row number for errors.
class ImportRow {
  const ImportRow({required this.number, required this.values});

  final int number;
  final List<String> values;

  String valueAt(int? index) {
    if (index == null || index < 0 || index >= values.length) return '';
    return values[index].trim();
  }
}

/// A parsed file: its columns, data rows and the available worksheet names.
class ImportTable {
  const ImportTable({
    required this.fileName,
    required this.sheetName,
    required this.sheetNames,
    required this.columns,
    required this.rows,
    required this.headerRowNumber,
  });

  final String fileName;
  final String sheetName;
  final List<String> sheetNames;
  final List<String> columns;
  final List<ImportRow> rows;
  final int headerRowNumber;

  bool get isEmpty => rows.isEmpty;
  int get columnCount => columns.length;
}

/// A source column in the file.
class ImportColumn {
  const ImportColumn({
    required this.index,
    required this.name,
    this.sample = '',
  });

  final int index;
  final String name;
  final String sample;
}

/// Which source column feeds each app field. One column can feed one field.
class ImportMapping {
  const ImportMapping([this._columns = const {}]);

  final Map<ImportField, int> _columns;

  Map<ImportField, int> get asMap => Map.unmodifiable(_columns);
  bool get isEmpty => _columns.isEmpty;
  int? columnFor(ImportField field) => _columns[field];

  ImportField? fieldFor(int column) {
    for (final entry in _columns.entries) {
      if (entry.value == column) return entry.key;
    }
    return null;
  }

  bool isMapped(ImportField field) => _columns.containsKey(field);

  ImportMapping withField(ImportField field, int? column) {
    final next = Map<ImportField, int>.from(_columns);
    next.remove(field);
    if (column != null) {
      next.removeWhere((_, value) => value == column);
      next[field] = column;
    }
    return ImportMapping(next);
  }

  ImportMapping removeColumn(int column) {
    final next = Map<ImportField, int>.from(_columns)
      ..removeWhere((_, value) => value == column);
    return ImportMapping(next);
  }

  ImportMapping clear() => const ImportMapping();

  /// Best-effort matching of familiar spreadsheet headings.
  factory ImportMapping.auto(List<String> columns) {
    final result = <ImportField, int>{};
    final taken = <int>{};
    final normalised = columns.map(ImportField.normalise).toList();

    for (final field in ImportField.values) {
      final match = _exactMatch(normalised, field.synonyms, taken);
      if (match != null) {
        result[field] = match;
        taken.add(match);
      }
    }

    for (final field in ImportField.values) {
      if (result.containsKey(field)) continue;
      // "code" is too short to fuzzy-match safely: "barcode" contains it.
      if (field == ImportField.code) continue;
      final match = _containsMatch(normalised, field.synonyms, taken);
      if (match != null) {
        result[field] = match;
        taken.add(match);
      }
    }
    return ImportMapping(result);
  }

  static int? _exactMatch(
    List<String> headers,
    List<String> synonyms,
    Set<int> taken,
  ) {
    for (final synonym in synonyms) {
      for (var i = 0; i < headers.length; i++) {
        if (taken.contains(i)) continue;
        if (headers[i] == synonym) return i;
      }
    }
    return null;
  }

  static int? _containsMatch(
    List<String> headers,
    List<String> synonyms,
    Set<int> taken,
  ) {
    for (final synonym in synonyms) {
      if (synonym.length < 3) continue;
      for (var i = 0; i < headers.length; i++) {
        if (taken.contains(i)) continue;
        final header = headers[i];
        if (header.length < 3) continue;
        if (header.contains(synonym) || synonym.contains(header)) return i;
      }
    }
    return null;
  }
}

/// One item ready to be written, with any non-fatal warnings for the preview.
class PlannedImportItem {
  const PlannedImportItem({
    required this.item,
    required this.rowNumber,
    required this.categoryName,
    required this.openingQuantity,
    this.warnings = const [],
  });

  final Item item;
  final int rowNumber;
  final String categoryName;
  final int openingQuantity;
  final List<String> warnings;
}

/// A row that cannot be imported, with the reason shown to the user.
class ImportIssue {
  const ImportIssue({required this.rowNumber, required this.message});

  final int rowNumber;
  final String message;
}

/// The complete, validated result of wiring a file to app fields.
class ImportPlan {
  const ImportPlan({
    required this.items,
    required this.newCategories,
    required this.issues,
    required this.totalRows,
    required this.openingMovements,
    this.blockingMessage,
  });

  final List<PlannedImportItem> items;
  final List<Category> newCategories;
  final List<ImportIssue> issues;
  final int totalRows;
  final int openingMovements;
  final String? blockingMessage;

  bool get canImport =>
      blockingMessage == null && items.isNotEmpty && totalRows > 0;
  int get skipped => issues.length;

  factory ImportPlan.blocked(String message, {required int totalRows}) =>
      ImportPlan(
        items: const [],
        newCategories: const [],
        issues: const [],
        totalRows: totalRows,
        openingMovements: 0,
        blockingMessage: message,
      );
}

/// What happened once the plan was written to the local database.
class ImportOutcome {
  const ImportOutcome({
    required this.createdItems,
    required this.createdCategories,
    required this.openingMovements,
    required this.skipped,
    required this.issues,
  });

  final int createdItems;
  final int createdCategories;
  final int openingMovements;
  final int skipped;
  final List<ImportIssue> issues;
}

/// The imported unit, accepting the common aliases people use in sheets.
ItemUnit parseImportUnit(String raw, ItemUnit fallback) =>
    tryParseImportUnit(raw) ?? fallback;

ItemUnit? tryParseImportUnit(String raw) {
  final value = ImportField.normalise(raw);
  if (value.isEmpty) return null;

  for (final unit in ItemUnit.values) {
    if (ImportField.normalise(unit.label) == value ||
        ImportField.normalise(unit.storageKey) == value) {
      return unit;
    }
  }

  const aliases = <String, ItemUnit>{
    'pc': ItemUnit.piece,
    'pcs': ItemUnit.piece,
    'pieces': ItemUnit.piece,
    'unit': ItemUnit.piece,
    'units': ItemUnit.piece,
    'each': ItemUnit.piece,
    'ea': ItemUnit.piece,
    'bx': ItemUnit.box,
    'boxes': ItemUnit.box,
    'rm': ItemUnit.ream,
    'reams': ItemUnit.ream,
    'l': ItemUnit.litre,
    'lt': ItemUnit.litre,
    'ltr': ItemUnit.litre,
    'litre': ItemUnit.litre,
    'liter': ItemUnit.litre,
    'litres': ItemUnit.litre,
    'liters': ItemUnit.litre,
    'kg': ItemUnit.kilogram,
    'kgs': ItemUnit.kilogram,
    'kilo': ItemUnit.kilogram,
    'kilogramme': ItemUnit.kilogram,
    'm': ItemUnit.metre,
    'mt': ItemUnit.metre,
    'mtr': ItemUnit.metre,
    'meters': ItemUnit.metre,
    'metres': ItemUnit.metre,
    'pk': ItemUnit.pack,
    'packs': ItemUnit.pack,
    'package': ItemUnit.pack,
    'pr': ItemUnit.pair,
    'pairs': ItemUnit.pair,
    'sets': ItemUnit.set,
    'rolls': ItemUnit.roll,
  };
  return aliases[value];
}
