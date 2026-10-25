import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/features/inventory/import/import_models.dart';
import 'package:kontaa/features/inventory/import/import_page.dart';
import 'package:kontaa/features/inventory/import/import_parser.dart';
import 'package:kontaa/features/inventory/import/item_importer.dart';
import 'package:kontaa/features/inventory/import/mapping_board.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';

import '../support/test_context.dart';

void main() {
  group('CSV parsing', () {
    test('reads headings, rows, blank rows and samples', () async {
      final bytes = Uint8List.fromList(
        utf8.encode(
          'Item name;Category;Unit;Unit cost;Opening quantity\r\n'
          'Exercise book;Stationery;Piece;1,200;40\r\n'
          ';;;\r\n'
          'Whiteboard marker;Stationery;Piece;900;10\r\n',
        ),
      );

      final table = await parseImportFile(bytes: bytes, fileName: 'items.csv');

      expect(table.columns, [
        'Item name',
        'Category',
        'Unit',
        'Unit cost',
        'Opening quantity',
      ]);
      expect(table.rows, hasLength(2));
      expect(table.rows.first.number, 2);
      expect(table.rows.first.values[0], 'Exercise book');
      expect(table.rows.last.number, 4);
    });

    test('auto-maps familiar headings', () async {
      final mapping = ImportMapping.auto(const [
        'Product Name',
        'Category Name',
        'UOM',
        'Unit Cost',
        'Opening Stock',
        'Minimum',
        'Order Qty',
        'Barcode',
        'Vendor',
        'Description',
      ]);

      expect(mapping.columnFor(ImportField.name), 0);
      expect(mapping.columnFor(ImportField.category), 1);
      expect(mapping.columnFor(ImportField.unit), 2);
      expect(mapping.columnFor(ImportField.unitCost), 3);
      expect(mapping.columnFor(ImportField.openingQuantity), 4);
      expect(mapping.columnFor(ImportField.reorderLevel), 5);
      expect(mapping.columnFor(ImportField.reorderQuantity), 6);
      expect(mapping.columnFor(ImportField.barcode), 7);
      expect(mapping.columnFor(ImportField.supplier), 8);
      expect(mapping.columnFor(ImportField.description), 9);
    });
  });

  group('XLSX parsing', () {
    test('reads shared strings, inline strings and numbers', () async {
      final table = await parseImportFile(
        bytes: _xlsx(),
        fileName: 'items.xlsx',
        sheetIndex: 0,
      );

      expect(table.sheetNames, ['Items', 'Archive']);
      expect(table.sheetName, 'Items');
      expect(table.columns, ['Item name', 'Category', 'Unit cost', 'Qty']);
      expect(table.rows, hasLength(2));
      expect(table.rows.first.values, [
        'Exercise book',
        'Stationery',
        '1200',
        '40',
      ]);
      expect(table.rows.last.values.first, 'Whiteboard marker');
    });

    test('can read a later worksheet', () async {
      final table = await parseImportFile(
        bytes: _xlsx(),
        fileName: 'items.xlsx',
        sheetIndex: 1,
      );

      expect(table.sheetName, 'Archive');
      expect(table.rows.first.values.first, 'Chalk');
    });
  });

  group('mapping board', () {
    testWidgets('wires a source column to a field by tapping', (tester) async {
      ImportMapping? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 900,
                height: 900,
                child: ImportMappingBoard(
                  columns: const [
                    ImportColumn(index: 0, name: 'Product Name'),
                    ImportColumn(index: 1, name: 'Category'),
                  ],
                  mapping: const ImportMapping(),
                  onChanged: (mapping) => changed = mapping,
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Product Name'));
      await tester.pump();
      await tester.tap(find.text('Item name'));
      await tester.pump();

      expect(changed, isNotNull);
      expect(changed!.columnFor(ImportField.name), 0);
    });

    testWidgets('wires a source column to a field by dragging', (tester) async {
      ImportMapping? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 900,
                height: 900,
                child: ImportMappingBoard(
                  columns: const [
                    ImportColumn(index: 0, name: 'Product Name'),
                    ImportColumn(index: 1, name: 'Category'),
                  ],
                  mapping: const ImportMapping(),
                  onChanged: (mapping) => changed = mapping,
                ),
              ),
            ),
          ),
        ),
      );

      final start = tester.getCenter(find.text('Product Name'));
      final end = tester.getCenter(find.text('Item name'));
      await tester.dragFrom(start, end - start);
      await tester.pump(const Duration(milliseconds: 100));

      expect(changed, isNotNull);
      expect(changed!.columnFor(ImportField.name), 0);
    });

    testWidgets('both column lists fill the same height', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 900,
                height: 900,
                child: ImportMappingBoard(
                  columns: const [
                    ImportColumn(index: 0, name: 'Excel A'),
                    ImportColumn(index: 1, name: 'Excel B'),
                    ImportColumn(index: 2, name: 'Excel C'),
                  ],
                  mapping: const ImportMapping(),
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final board = tester.getRect(find.byType(ImportMappingBoard));

      // Nodes are vertically centred in their slot, so the node rects give
      // the slot centres regardless of how much padding each column gets.
      Rect nodeRect(String label) => tester.getRect(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );

      final firstField = nodeRect('Item name');
      final lastField = nodeRect('Opening quantity');
      final firstSource = nodeRect('Excel A');
      final lastSource = nodeRect('Excel C');

      final fieldSlot =
          (lastField.center.dy - firstField.center.dy) /
          (ImportField.values.length - 1);
      final sourceSlot = (lastSource.center.dy - firstSource.center.dy) / 2;

      expect(firstField.center.dy - fieldSlot / 2, closeTo(board.top, 1));
      expect(lastField.center.dy + fieldSlot / 2, closeTo(board.bottom, 1));
      expect(firstSource.center.dy - sourceSlot / 2, closeTo(board.top, 1));
      expect(lastSource.center.dy + sourceSlot / 2, closeTo(board.bottom, 1));
    });
  });

  group('import page', () {
    testWidgets('opens with the file chooser', (tester) async {
      late TestContext ctx;
      await tester.runAsync(() async {
        ctx = await TestContext.create();
      });
      final data = AppData(ctx.db);
      addTearDown(ctx.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDataProvider.overrideWith((ref) => data)],
          child: const MaterialApp(home: ItemImportPage()),
        ),
      );
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Choose file').evaluate().isNotEmpty) break;
      }

      expect(find.text('Bring your item list with you'), findsOneWidget);
      expect(find.text('Choose file'), findsOneWidget);
    });
  });

  group('planning and importing', () {
    late TestContext ctx;
    late AppData data;

    setUp(() async {
      ctx = await TestContext.create();
      data = AppData(ctx.db);
      await ctx.givenStore(id: 'store_main', name: 'Main Store');
      await ctx.givenCategory(name: 'Stationery', id: 'cat_stationery');
    });

    tearDown(() async {
      await ctx.dispose();
    });

    Future<ImportPlan> planFor(String csv) async {
      final table = await parseImportFile(
        bytes: Uint8List.fromList(utf8.encode(csv)),
        fileName: 'items.csv',
      );
      final setup = await ImportSetup.load(data, userId: 'usr_test');
      return ItemImportPlanner(setup).build(
        table: table,
        mapping: ImportMapping.auto(table.columns),
        defaultCategoryId: 'cat_stationery',
        defaultUnit: ItemUnit.piece,
        createMissingCategories: true,
        importOpeningStock: true,
      );
    }

    test('creates categories, items and opening receipts atomically', () async {
      final plan = await planFor(
        'Item name,Category,Unit,Reorder level,Reorder quantity,Unit cost,'
        'Opening quantity,Description\n'
        'Exercise book,Stationery,Piece,20,50,1200,40,48 pages\n'
        'Floor cleaner,Cleaning,Litre,5,10,2500,6,Concentrate\n',
      );

      expect(plan.blockingMessage, isNull);
      expect(plan.items, hasLength(2));
      expect(plan.newCategories, hasLength(1));
      expect(plan.newCategories.single.name, 'Cleaning');
      expect(plan.openingMovements, 2);
      expect(plan.items.first.item.code, 'ITM-0001');
      expect(plan.items.last.item.code, 'ITM-0002');
      expect(plan.items.last.item.unit, ItemUnit.litre);

      final setup = await ImportSetup.load(data, userId: 'usr_test');
      final outcome = await ItemImporter(
        setup,
      ).apply(plan, storeId: 'store_main', sourceName: 'items.csv');

      expect(outcome.createdItems, 2);
      expect(outcome.createdCategories, 1);
      expect(outcome.openingMovements, 2);
      expect(await data.categories.count(), 2);
      expect(await data.items.count(), 2);
      expect(await data.movements.count(), 2);

      final store = await data.stores.findById('store_main');
      final cleaner = await data.items.findByCode('ITM-0002');
      expect(store, isNotNull);
      expect(cleaner, isNotNull);
      expect(await data.movements.quantityOnHand(cleaner!.id, store!.id), 6);
    });

    test('keeps a supplied code and skips duplicate codes', () async {
      final plan = await planFor(
        'Item name,Item code,Category\n'
        'Exercise book,STN-100,Stationery\n'
        'Whiteboard marker,STN-100,Stationery\n',
      );

      expect(plan.items, hasLength(1));
      expect(plan.items.single.item.code, 'STN-100');
      expect(plan.skipped, 1);
      expect(plan.issues.single.rowNumber, 3);
      expect(plan.issues.single.message, contains('already used'));
    });

    test(
      'reports unknown categories and unrecognised units as warnings',
      () async {
        final plan = await planFor(
          'Item name,Category,Unit,Opening quantity\n'
          'Exercise book,Stationery,Dozen,12\n',
        );

        expect(plan.items, hasLength(1));
        expect(plan.items.single.warnings, hasLength(1));
        expect(plan.items.single.warnings.single, contains('Dozen'));
        expect(plan.items.single.item.unit, ItemUnit.piece);
      },
    );

    test('blocks until the name field is wired', () async {
      final table = await parseImportFile(
        bytes: Uint8List.fromList(
          utf8.encode('Product,Category\nBook,Stationery\n'),
        ),
        fileName: 'items.csv',
      );
      final setup = await ImportSetup.load(data, userId: 'usr_test');
      final plan = ItemImportPlanner(setup).build(
        table: table,
        mapping: const ImportMapping(),
        defaultCategoryId: 'cat_stationery',
        defaultUnit: ItemUnit.piece,
        createMissingCategories: true,
        importOpeningStock: true,
      );

      expect(plan.canImport, isFalse);
      expect(plan.blockingMessage, contains('Item name'));
    });
  });
}

Uint8List _xlsx() {
  final archive = Archive();

  void add(String name, String content) {
    archive.add(ArchiveFile.string(name, content));
  }

  add(
    'xl/workbook.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets>'
        '<sheet name="Items" sheetId="1" r:id="rId1"/>'
        '<sheet name="Archive" sheetId="2" r:id="rId2"/>'
        '</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'
        '</Relationships>',
  );
  add(
    'xl/sharedStrings.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<si><t>Item name</t></si>'
        '<si><t>Category</t></si>'
        '<si><t>Unit cost</t></si>'
        '<si><t>Qty</t></si>'
        '<si><r><t>Exercise</t></r><r><t> book</t></r></si>'
        '<si><t>Stationery</t></si>'
        '<si><t>Whiteboard marker</t></si>'
        '<si><t>Chalk</t></si>'
        '</sst>',
  );
  add(
    'xl/worksheets/sheet1.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData>'
        '<row r="1">'
        '<c r="A1" t="s"><v>0</v></c>'
        '<c r="B1" t="s"><v>1</v></c>'
        '<c r="C1" t="s"><v>2</v></c>'
        '<c r="D1" t="s"><v>3</v></c>'
        '</row>'
        '<row r="2">'
        '<c r="A2" t="s"><v>4</v></c>'
        '<c r="B2" t="s"><v>5</v></c>'
        '<c r="C2"><v>1200</v></c>'
        '<c r="D2"><v>40</v></c>'
        '</row>'
        '<row r="3">'
        '<c r="A3" t="inlineStr"><is><t>Whiteboard marker</t></is></c>'
        '<c r="B3" t="s"><v>5</v></c>'
        '<c r="C3"><v>900</v></c>'
        '<c r="D3"><v>10</v></c>'
        '</row>'
        '</sheetData></worksheet>',
  );
  add(
    'xl/worksheets/sheet2.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData>'
        '<row r="1"><c r="A1" t="s"><v>0</v></c></row>'
        '<row r="2"><c r="A2" t="s"><v>7</v></c></row>'
        '</sheetData></worksheet>',
  );

  return ZipEncoder().encodeBytes(archive);
}
