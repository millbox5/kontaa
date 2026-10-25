import '../../../data/local/app_data.dart';
import '../../../domain/enums.dart';
import '../../../domain/models/inventory.dart';
import '../../../domain/models/movement.dart';
import '../../../domain/models/supplier.dart';
import 'import_models.dart';

/// Everything the planner needs from the local database, loaded once per file.
class ImportSetup {
  const ImportSetup({
    required this.data,
    required this.categories,
    required this.suppliers,
    required this.stores,
    required this.defaultStore,
    required this.userId,
    required this.nextItemCode,
    required this.nextCategoryCode,
    required this.existingItemCodes,
    required this.currency,
  });

  final AppData data;
  final List<Category> categories;
  final List<Supplier> suppliers;
  final List<Store> stores;
  final Store defaultStore;
  final String userId;
  final String nextItemCode;
  final String nextCategoryCode;
  final Set<String> existingItemCodes;
  final String currency;

  static Future<ImportSetup> load(
    AppData data, {
    required String userId,
  }) async {
    final categories = await data.categories.active();
    final suppliers = await data.suppliers.active();
    final stores = await data.stores.ordered();
    final defaultStore = await data.ensureDefaultStore();
    final rows = await data.items.raw('SELECT code FROM items');
    final school = await data.school.current();
    return ImportSetup(
      data: data,
      categories: categories,
      suppliers: suppliers,
      stores: stores,
      defaultStore: defaultStore,
      userId: userId,
      nextItemCode: await data.items.nextCode(),
      nextCategoryCode: await data.categories.nextCode(),
      currency: school?.currency ?? 'RWF',
      existingItemCodes: {
        for (final row in rows)
          if (row['code'] is String)
            (row['code'] as String).trim().toLowerCase(),
      },
    );
  }
}

/// Validates mapped rows and turns them into an atomic write plan.
class ItemImportPlanner {
  const ItemImportPlanner(this.setup);

  final ImportSetup setup;

  ImportPlan build({
    required ImportTable table,
    required ImportMapping mapping,
    required String? defaultCategoryId,
    required ItemUnit defaultUnit,
    required bool createMissingCategories,
    required bool importOpeningStock,
  }) {
    if (!mapping.isMapped(ImportField.name)) {
      return ImportPlan.blocked(
        'Wire a file column to Item name before importing.',
        totalRows: table.rows.length,
      );
    }
    if (defaultCategoryId == null && !mapping.isMapped(ImportField.category)) {
      return ImportPlan.blocked(
        'Choose a default category, or wire a category column.',
        totalRows: table.rows.length,
      );
    }

    final categoriesByName = <String, Category>{
      for (final category in setup.categories)
        ImportField.normalise(category.name): category,
      for (final category in setup.categories)
        ImportField.normalise(category.code): category,
    };
    final suppliersByName = <String, Supplier>{
      for (final supplier in setup.suppliers)
        ImportField.normalise(supplier.name): supplier,
      for (final supplier in setup.suppliers)
        if (supplier.code.trim().isNotEmpty)
          ImportField.normalise(supplier.code): supplier,
    };

    final newCategories = <Category>[];
    final usedCodes = <String>{...setup.existingItemCodes};
    final itemCodes = _CodeSequence.from(
      setup.nextItemCode,
      prefix: 'ITM',
      pad: 4,
    );
    final categoryCodes = _CodeSequence.from(
      setup.nextCategoryCode,
      prefix: 'CAT',
      pad: 3,
    );
    final now = DateTime.now().toUtc();
    final items = <PlannedImportItem>[];
    final issues = <ImportIssue>[];
    var openingMovements = 0;

    for (final row in table.rows) {
      final warnings = <String>[];
      final name = _value(row, mapping, ImportField.name);
      if (name.isEmpty) {
        issues.add(
          ImportIssue(rowNumber: row.number, message: 'Item name is empty.'),
        );
        continue;
      }

      Category? category;
      final categoryRaw = _value(row, mapping, ImportField.category);
      if (categoryRaw.isNotEmpty) {
        category = categoriesByName[ImportField.normalise(categoryRaw)];
        if (category == null && createMissingCategories) {
          final code = categoryCodes.take();
          category = Category(
            id: setup.data.newId(),
            code: code,
            name: categoryRaw,
            createdAt: now,
            updatedAt: now,
          );
          newCategories.add(category);
          categoriesByName[ImportField.normalise(categoryRaw)] = category;
          categoriesByName[ImportField.normalise(code)] = category;
        }
        if (category == null) {
          issues.add(
            ImportIssue(
              rowNumber: row.number,
              message:
                  'Category "$categoryRaw" does not exist. Turn on '
                  '"Create missing categories" or fix the file.',
            ),
          );
          continue;
        }
      } else {
        category = _findCategory(setup.categories, defaultCategoryId);
        if (category == null) {
          issues.add(
            ImportIssue(
              rowNumber: row.number,
              message: 'No category was chosen for this row.',
            ),
          );
          continue;
        }
      }

      var code = _value(row, mapping, ImportField.code);
      if (code.isEmpty) {
        code = itemCodes.take(usedCodes);
      } else if (usedCodes.contains(code.toLowerCase())) {
        issues.add(
          ImportIssue(
            rowNumber: row.number,
            message: 'Item code "$code" is already used.',
          ),
        );
        continue;
      }
      usedCodes.add(code.toLowerCase());

      final unitRaw = _value(row, mapping, ImportField.unit);
      final unit = unitRaw.isEmpty
          ? defaultUnit
          : tryParseImportUnit(unitRaw) ?? defaultUnit;
      if (unitRaw.isNotEmpty && tryParseImportUnit(unitRaw) == null) {
        warnings.add(
          'Unit "$unitRaw" is not recognised; using ${defaultUnit.label}.',
        );
      }

      final reorderLevel = _parseInt(
        _value(row, mapping, ImportField.reorderLevel),
        warnings: warnings,
        label: 'Reorder level',
      );
      final reorderQuantity = _parseInt(
        _value(row, mapping, ImportField.reorderQuantity),
        warnings: warnings,
        label: 'Reorder quantity',
      );
      final unitCost = _parseDouble(
        _value(row, mapping, ImportField.unitCost),
        warnings: warnings,
        label: 'Unit cost',
      );

      Supplier? supplier;
      final supplierRaw = _value(row, mapping, ImportField.supplier);
      if (supplierRaw.isNotEmpty) {
        supplier = suppliersByName[ImportField.normalise(supplierRaw)];
        if (supplier == null) {
          warnings.add(
            'Supplier "$supplierRaw" was not found; the item is imported '
            'without a preferred supplier.',
          );
        }
      }

      final openingQuantity = importOpeningStock
          ? _parseInt(
              _value(row, mapping, ImportField.openingQuantity),
              warnings: warnings,
              label: 'Opening quantity',
            )
          : 0;

      final barcode = _value(row, mapping, ImportField.barcode);
      final item = Item(
        id: setup.data.newId(),
        code: code,
        name: name,
        categoryId: category.id,
        unit: unit,
        barcode: barcode.isEmpty ? null : barcode,
        supplierId: supplier?.id,
        reorderLevel: reorderLevel,
        reorderQuantity: reorderQuantity,
        unitCost: unitCost,
        description: _value(row, mapping, ImportField.description),
        createdAt: now,
        updatedAt: now,
      );

      if (openingQuantity > 0) openingMovements++;
      items.add(
        PlannedImportItem(
          item: item,
          rowNumber: row.number,
          categoryName: category.name,
          openingQuantity: openingQuantity,
          warnings: warnings,
        ),
      );
    }

    return ImportPlan(
      items: items,
      newCategories: newCategories,
      issues: issues,
      totalRows: table.rows.length,
      openingMovements: openingMovements,
    );
  }

  static Category? _findCategory(List<Category> categories, String? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
    }
    return null;
  }

  static String _value(
    ImportRow row,
    ImportMapping mapping,
    ImportField field,
  ) => row.valueAt(mapping.columnFor(field));

  static int _parseInt(
    String raw, {
    required List<String> warnings,
    required String label,
  }) {
    if (raw.isEmpty) return 0;
    final cleaned = raw.replaceAll(RegExp(r'[,\s]'), '');
    final value = int.tryParse(cleaned) ?? double.tryParse(cleaned)?.round();
    if (value == null) {
      warnings.add('$label "$raw" is not a number; using 0.');
      return 0;
    }
    if (value < 0) {
      warnings.add('$label cannot be negative; using 0.');
      return 0;
    }
    return value;
  }

  static double _parseDouble(
    String raw, {
    required List<String> warnings,
    required String label,
  }) {
    if (raw.isEmpty) return 0;
    var cleaned = raw.replaceAll(RegExp(r'[,\s]'), '');
    cleaned = cleaned.replaceAll(RegExp(r'[^0-9.\-]'), '');
    final value = double.tryParse(cleaned);
    if (value == null) {
      warnings.add('$label "$raw" is not a number; using 0.');
      return 0;
    }
    if (value < 0) {
      warnings.add('$label cannot be negative; using 0.');
      return 0;
    }
    return value;
  }
}

/// Writes a validated plan in one transaction, including opening receipts.
class ItemImporter {
  const ItemImporter(this.setup);

  final ImportSetup setup;

  Future<ImportOutcome> apply(
    ImportPlan plan, {
    required String storeId,
    required String sourceName,
  }) async {
    if (!plan.canImport) {
      throw StateError(plan.blockingMessage ?? 'Nothing to import.');
    }
    final database = await setup.data.db.database;
    final store = _storeById(storeId) ?? setup.defaultStore;
    final now = DateTime.now().toUtc();
    final reference =
        'IMP-${now.millisecondsSinceEpoch % 100000000}'
        '${setup.userId.hashCode.abs() % 1000}';

    await database.transaction((txn) async {
      for (final category in plan.newCategories) {
        await setup.data.categories.save(category, executor: txn);
      }
      var index = 0;
      for (final planned in plan.items) {
        await setup.data.items.save(planned.item, executor: txn);
        if (planned.openingQuantity > 0) {
          index++;
          await setup.data.movements.save(
            StockMovement(
              id: setup.data.newId(),
              type: MovementType.receipt,
              itemId: planned.item.id,
              storeId: store.id,
              quantity: planned.openingQuantity,
              unitCost: planned.item.unitCost,
              occurredAt: now,
              createdBy: setup.userId,
              reference: '$reference-$index',
              note: 'Opening stock imported from $sourceName',
              createdAt: now,
              updatedAt: now,
            ),
            executor: txn,
          );
        }
      }
    });

    return ImportOutcome(
      createdItems: plan.items.length,
      createdCategories: plan.newCategories.length,
      openingMovements: plan.openingMovements,
      skipped: plan.skipped,
      issues: plan.issues,
    );
  }

  Store? _storeById(String id) {
    for (final store in setup.stores) {
      if (store.id == id) return store;
    }
    return null;
  }
}

/// Generates sequential codes without touching the database for every row.
class _CodeSequence {
  _CodeSequence(this._next, {required this.prefix, required this.pad});

  final String prefix;
  final int pad;
  int _next;

  factory _CodeSequence.from(
    String nextCode, {
    required String prefix,
    required int pad,
  }) {
    var next = 1;
    final parts = nextCode.split('-');
    if (parts.length > 1) {
      next = int.tryParse(parts.last) ?? 1;
    }
    return _CodeSequence(next, prefix: prefix, pad: pad);
  }

  String take([Set<String>? used]) {
    String code;
    do {
      code = '$prefix-${_next.toString().padLeft(pad, '0')}';
      _next++;
    } while (used?.contains(code.toLowerCase()) == true);
    return code;
  }
}
