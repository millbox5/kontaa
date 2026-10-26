import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/services/reports/report_engine.dart';
import 'package:kontaa/services/reports/report_period.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late AppData data;
  late ReportEngine engine;
  late Directory out;
  final t0 = DateTime.utc(2026, 3, 1);
  const all = ReportPeriod(kind: PeriodKind.allTime, label: 'All time');

  Future<void> move(
    String item,
    MovementType type,
    int qty,
    DateTime at, {
    double cost = 100,
  }) async {
    final store = await data.ensureDefaultStore();
    await data.movements.save(
      StockMovement(
        id: data.newId(),
        type: type,
        itemId: item,
        storeId: store.id,
        quantity: qty,
        unitCost: cost,
        occurredAt: at,
        createdBy: 'keeper',
        createdAt: at,
        updatedAt: at,
      ),
    );
  }

  setUp(() async {
    data = await AppData.inMemory();
    engine = ReportEngine(data);
    out = await Directory.systemTemp.createTemp('kontaa_reports');
    await data.categories.save(
      Category(
        id: 'c1',
        code: 'CAT-1',
        name: 'Lab',
        createdAt: t0,
        updatedAt: t0,
      ),
    );
    await data.departments.save(
      Department(
        id: 'sci',
        code: 'DEP-1',
        name: 'Science',
        createdAt: t0,
        updatedAt: t0,
      ),
    );
    for (final (id, reorder) in [('beaker', 10), ('flask', 5)]) {
      await data.items.save(
        Item(
          id: id,
          code: 'ITM-$id',
          name: id,
          categoryId: 'c1',
          departmentId: 'sci',
          unit: ItemUnit.piece,
          reorderLevel: reorder,
          reorderQuantity: 20,
          createdAt: t0,
          updatedAt: t0,
        ),
      );
    }
    await move('beaker', MovementType.receipt, 50, t0, cost: 200);
    await move('beaker', MovementType.issue, 45, DateTime.utc(2026, 4, 10));
    await move('flask', MovementType.receipt, 30, DateTime.utc(2026, 5, 1));
  });

  tearDown(() async {
    await data.close();
    await out.delete(recursive: true);
  });

  test('inventory valuation as at the end of a period', () async {
    final rows = await engine.preview(ReportType.inventoryValue, all);
    final beaker = rows.firstWhere((r) => r[1] == 'beaker');
    expect(beaker[5], 5);
    expect(beaker[3], 'Science');
    expect(beaker[9], 'Low');

    // Before the flask arrived, it had nothing.
    final march = ReportPeriod(
      kind: PeriodKind.custom,
      label: 'March',
      from: DateTime.utc(2026, 3, 1),
      to: DateTime.utc(2026, 3, 31, 23, 59),
    );
    final then = await engine.preview(ReportType.inventoryValue, march);
    expect(then.firstWhere((r) => r[1] == 'flask')[5], 0);
    expect(then.firstWhere((r) => r[1] == 'beaker')[5], 50);
  });

  test('stock summary carries opening into closing', () async {
    final april = ReportPeriod(
      kind: PeriodKind.custom,
      label: 'April',
      from: DateTime.utc(2026, 4, 1),
      to: DateTime.utc(2026, 4, 30, 23, 59),
    );
    final beaker = (await engine.preview(
      ReportType.stockSummary,
      april,
    )).firstWhere((r) => r[1] == 'beaker');
    expect(beaker.sublist(3, 8), [50, 0, 45, 0, 5]);
  });

  test('movements split into in and out', () async {
    final rows = await engine.preview(ReportType.movements, all);
    expect(rows, hasLength(3));
    final issue = rows.firstWhere((r) => r[2] == 'Issue');
    expect(issue[6], 0);
    expect(issue[7], 45);
    final summary = await engine.summarize(ReportType.movements, all);
    expect(summary.figures['Units in'], '80');
    expect(summary.figures['Units out'], '45');
  });

  test('low stock lists only items at or below reorder level', () async {
    final rows = await engine.preview(ReportType.lowStock, all);
    expect(rows.map((r) => r[1]), ['beaker']);
    expect(rows.single[7], 5, reason: 'shortfall');
    expect(rows.single[8], 20, reason: 'suggested order');
  });

  test('requisition history names requester, approvers and issuer', () async {
    await data.departments.setApprovers('sci', ['a'], assignedBy: 'admin');
    final service = RequisitionService(data);
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'flask', quantity: 3)],
      purpose: 'Practical',
    )).single;
    await service.decide(
      requisitionId: req.id,
      userId: 'a',
      decision: ApprovalDecision.approved,
      canOverride: false,
      canApproveLegacy: false,
    );
    final row = (await engine.preview(ReportType.requisitions, all)).single;
    expect(row[0], req.code);
    expect(row[4], 'Practical');
    expect(row[5], 'flask 3/3/0');
    expect(row[6], 'Ready to issue');
    expect(row[7], contains('approved'));
  });

  test(
    'exports have no row limit: 3,000 movements to CSV and PDF',
    () async {
      final store = await data.ensureDefaultStore();
      final db = await data.db.database;
      final batch = db.batch();
      for (var i = 0; i < 3000; i++) {
        final at = DateTime.utc(
          2026,
          6,
          1,
        ).add(Duration(minutes: i)).toIso8601String();
        batch.insert('stock_movements', {
          'id': 'bulk_$i',
          'type': 'receipt',
          'item_id': 'beaker',
          'store_id': store.id,
          'quantity': 1,
          'unit_cost': 10,
          'occurred_at': at,
          'reference': 'B$i',
          'note': '',
          'created_by': 'keeper',
          'created_at': at,
          'updated_at': at,
        });
      }
      await batch.commit(noResult: true);

      final csvPath = await engine.exportCsv(
        ReportType.movements,
        all,
        directory: out,
        schoolName: 'Test School',
      );
      final lines = File(csvPath).readAsLinesSync();
      // Six header lines, then every movement.
      expect(lines.length, 6 + 3003);
      // A UTF-8 byte-order mark first, so Excel reads the file correctly.
      expect(File(csvPath).readAsBytesSync().take(3), [0xEF, 0xBB, 0xBF]);

      final pdfPath = await engine.exportPdf(
        ReportType.movements,
        all,
        directory: out,
        schoolName: 'Test School',
      );
      final bytes = File(pdfPath).readAsBytesSync();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      final pages = RegExp(
        r'/Type\s*/Page[^s]',
      ).allMatches(String.fromCharCodes(bytes)).length;
      expect(pages, greaterThan(20), reason: 'the old 20-page cap is gone');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  group('periods', () {
    final terms = [
      SchoolTerm(
        name: 'Term 1',
        start: DateTime(2026, 9, 7),
        end: DateTime(2026, 12, 18),
      ),
      SchoolTerm(
        name: 'Term 2',
        start: DateTime(2027, 1, 11),
        end: DateTime(2027, 4, 2),
      ),
      SchoolTerm(
        name: 'Term 3',
        start: DateTime(2027, 4, 19),
        end: DateTime(2027, 7, 16),
      ),
    ];

    test('this term is the one holding today', () {
      final p = ReportPeriod.resolve(
        PeriodKind.thisTerm,
        terms: terms,
        now: DateTime(2026, 10, 26),
      );
      expect(p.label, startsWith('Term 1'));
      expect(p.from, DateTime(2026, 9, 7).toUtc());
    });

    test('between terms, the last finished term counts', () {
      final p = ReportPeriod.resolve(
        PeriodKind.thisTerm,
        terms: terms,
        now: DateTime(2027, 1, 3),
      );
      expect(p.label, startsWith('Term 1'));
    });

    test('this year spans the academic year', () {
      final p = ReportPeriod.resolve(
        PeriodKind.thisYear,
        terms: terms,
        now: DateTime(2027, 2, 1),
      );
      expect(p.from, DateTime(2026, 9, 7).toUtc());
      expect(p.to!.toLocal().month, 7);
    });

    test('without terms, this year is the calendar year', () {
      final p = ReportPeriod.resolve(
        PeriodKind.thisYear,
        terms: const [],
        now: DateTime(2026, 10, 26),
      );
      expect(p.label, startsWith('2026'));
    });

    test('terms round-trip through settings', () {
      final decoded = SchoolTerm.decodeList(SchoolTerm.encodeList(terms));
      expect(decoded.map((t) => t.name), ['Term 1', 'Term 2', 'Term 3']);
    });
  });
}
