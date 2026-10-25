import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/domain/models/supplier.dart';

import '../support/test_context.dart';

void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  group('stock arithmetic', () {
    test('receipts add and issues subtract', () async {
      final pair = await ctx.givenStoreAndItem();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 40,
      );
      await ctx.recordMovement(
        type: MovementType.issue,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 15,
      );

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        25,
      );
    });

    test('a return adds stock back and a disposal removes it', () async {
      final pair = await ctx.givenStoreAndItem();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 10,
      );
      await ctx.recordMovement(
        type: MovementType.returnIn,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 2,
      );
      await ctx.recordMovement(
        type: MovementType.disposal,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 3,
      );

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        9,
      );
    });

    test('adjustments carry a signed variance', () async {
      final pair = await ctx.givenStoreAndItem();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 30,
      );
      // Three books found on the floor: the ledger was wrong by -3.
      await ctx.recordMovement(
        type: MovementType.adjustment,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: -3,
      );

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        27,
      );
    });

    test('a transfer is an outflow from the source store', () async {
      final source = await ctx.givenStore(id: 'store_main', name: 'Main Store');
      final destination = await ctx.givenStore(
        id: 'store_lab',
        name: 'Lab Store',
        isDefault: false,
      );
      final item = await ctx.givenItemWithCategory();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: source.id,
        quantity: 20,
      );
      await ctx.recordMovement(
        type: MovementType.transfer,
        itemId: item.id,
        storeId: source.id,
        quantity: 5,
        destinationStoreId: destination.id,
      );

      expect(await ctx.movements.quantityOnHand(item.id, source.id), 15);

      // A paired receipt is what puts stock into the destination.
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: destination.id,
        quantity: 5,
      );
      expect(await ctx.movements.quantityOnHand(item.id, destination.id), 5);

      // Total across both stores is unchanged by a transfer.
      expect(
        await ctx.movements.quantityOnHand(item.id, source.id) +
            await ctx.movements.quantityOnHand(item.id, destination.id),
        20,
      );
    });

    test('stores keep separate balances', () async {
      final main = await ctx.givenStore(id: 's1', name: 'Main');
      final lab = await ctx.givenStore(id: 's2', name: 'Lab', isDefault: false);
      final item = await ctx.givenItemWithCategory();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: main.id,
        quantity: 7,
      );
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: lab.id,
        quantity: 11,
      );

      expect(await ctx.movements.quantityOnHand(item.id, main.id), 7);
      expect(await ctx.movements.quantityOnHand(item.id, lab.id), 11);
    });

    test('soft-deleted movements no longer count', () async {
      final pair = await ctx.givenStoreAndItem();
      final movement = await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 12,
      );

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        12,
      );

      await ctx.movements.softDelete(movement.id);

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        0,
      );
    });
  });

  group('stock levels and valuation', () {
    test('stockLevels reports quantity and value per item', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 10,
        unitCost: 500,
      );

      final levels = await ctx.items.stockLevels(storeId: pair.store.id);

      expect(levels, hasLength(1));
      expect(levels.single.quantity, 10);
      expect(levels.single.value, 5000);
      expect(levels.single.unitCost, 500);
      expect(levels.single.itemName, 'Exercise Book');
      expect(levels.single.storeName, 'Main Store');
    });

    test('an item with no movements is still listed at zero', () async {
      final pair = await ctx.givenStoreAndItem();

      final levels = await ctx.items.stockLevels(storeId: pair.store.id);

      expect(levels, hasLength(1));
      expect(levels.single.quantity, 0);
      expect(levels.single.isOutOfStock, isTrue);
    });

    test(
      'lowStockOnly filters to items at or below the reorder level',
      () async {
        final pair = await ctx.givenStoreAndItem(reorderLevel: 10);
        final other = await ctx.givenItem(
          id: 'item_chalk',
          categoryId: 'cat_stationery',
          name: 'Chalk',
          reorderLevel: 5,
        );

        await ctx.recordMovement(
          type: MovementType.receipt,
          itemId: pair.item.id,
          storeId: pair.store.id,
          quantity: 4, // below 10 -> flagged
        );
        await ctx.recordMovement(
          type: MovementType.receipt,
          itemId: other.id,
          storeId: pair.store.id,
          quantity: 50, // well above 5
        );

        final low = await ctx.items.stockLevels(lowStockOnly: true);
        expect(low.map((l) => l.itemName), ['Exercise Book']);
      },
    );

    test(
      'lowStock report carries category and suggested reorder quantity',
      () async {
        final pair = await ctx.givenStoreAndItem(reorderLevel: 10);
        await ctx.recordMovement(
          type: MovementType.receipt,
          itemId: pair.item.id,
          storeId: pair.store.id,
          quantity: 2,
        );

        final rows = await ctx.movements.lowStock();

        expect(rows, hasLength(1));
        expect(rows.single['item_name'], 'Exercise Book');
        expect(rows.single['category_name'], 'Stationery');
        expect(rows.single['quantity'], 2);
        expect(rows.single['reorder_quantity'], 20);
      },
    );

    test('stockValue totals the whole school or one store', () async {
      final main = await ctx.givenStore(id: 's1', name: 'Main');
      final lab = await ctx.givenStore(id: 's2', name: 'Lab', isDefault: false);
      final item = await ctx.givenItemWithCategory();

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: main.id,
        quantity: 10,
        unitCost: 500,
      );
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: item.id,
        storeId: lab.id,
        quantity: 2,
        unitCost: 500,
      );

      expect(await ctx.movements.stockValue(), 6000);
      expect(await ctx.movements.stockValue(storeId: main.id), 5000);
      expect(await ctx.movements.stockValue(storeId: lab.id), 1000);
    });

    test('valueByCategory groups items by category', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 6,
        unitCost: 500,
      );

      final rows = await ctx.movements.valueByCategory();

      expect(rows, hasLength(1));
      expect(rows.single['category_name'], 'Stationery');
      expect(rows.single['value'], 3000);
      expect(rows.single['items'], 1);
    });
  });

  group('reporting queries', () {
    test('dailyTotals splits receipts from issues', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 30,
        occurredAt: DateTime.utc(2026, 3, 10, 9),
      );
      await ctx.recordMovement(
        type: MovementType.issue,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 4,
        occurredAt: DateTime.utc(2026, 3, 10, 14),
      );
      await ctx.recordMovement(
        type: MovementType.issue,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 6,
        occurredAt: DateTime.utc(2026, 3, 11, 10),
      );

      final rows = await ctx.movements.dailyTotals(
        from: DateTime.utc(2026, 3, 1),
        to: DateTime.utc(2026, 3, 31),
      );

      expect(rows, hasLength(2));
      expect(rows[0]['day'], '2026-03-10');
      expect(rows[0]['received'], 30);
      expect(rows[0]['issued'], 4);
      expect(rows[0]['movements'], 2);
      expect(rows[1]['day'], '2026-03-11');
      expect(rows[1]['issued'], 6);
    });

    test('topIssuedItems ranks by quantity consumed', () async {
      final pair = await ctx.givenStoreAndItem();
      final second = await ctx.givenItem(
        id: 'item_chalk',
        categoryId: 'cat_stationery',
        name: 'Chalk',
      );

      await ctx.recordMovement(
        type: MovementType.issue,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 5,
      );
      await ctx.recordMovement(
        type: MovementType.issue,
        itemId: second.id,
        storeId: pair.store.id,
        quantity: 40,
      );

      final rows = await ctx.movements.topIssuedItems(
        from: DateTime.utc(2026, 1, 1),
        to: DateTime.utc(2026, 12, 31),
      );

      expect(rows.first['item_name'], 'Chalk');
      expect(rows.first['quantity'], 40);
      expect(rows.last['item_name'], 'Exercise Book');
    });

    test('purchasesBySupplier sums receipt value per supplier', () async {
      final pair = await ctx.givenStoreAndItem();
      final now = DateTime.utc(2026, 1, 1);
      await ctx.suppliers.save(
        Supplier(
          id: 'sup_1',
          code: 'SUP-001',
          name: 'Kigali Books Ltd',
          createdAt: now,
          updatedAt: now,
        ),
      );

      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 10,
        unitCost: 500,
        supplierId: 'sup_1',
      );
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 4,
        unitCost: 500,
        supplierId: 'sup_1',
      );

      final rows = await ctx.movements.purchasesBySupplier(
        from: DateTime.utc(2026, 1, 1),
        to: DateTime.utc(2026, 12, 31),
      );

      expect(rows, hasLength(1));
      expect(rows.single['supplier_name'], 'Kigali Books Ltd');
      expect(rows.single['receipts'], 2);
      expect(rows.single['value'], 7000);
    });
  });

  group('requisitions', () {
    // Each draft gets its own id and item code, otherwise `save` would replace
    // the previous requisition through the unique id/code columns.
    var sequence = 0;

    Future<Requisition> draftWithLine({int quantity = 12}) async {
      sequence++;
      final id = 'req_$sequence';
      final lineId = 'line_$sequence';
      final now = DateTime.utc(2026, 4, 1);

      // Idempotent: re-saving the same id and code is a no-op replace, but it
      // guarantees the foreign keys the requisition lines depend on exist.
      final category = await ctx.givenCategory();
      final store = await ctx.givenStore();
      final item = await ctx.givenItem(
        id: 'item_req_$sequence',
        categoryId: category.id,
        name: 'Exercise Book $sequence',
      );

      final requisition = Requisition(
        id: id,
        code: await ctx.requisitions.nextCode(),
        department: 'Sciences',
        requestedBy: 'usr_hod',
        requestedAt: now,
        storeId: store.id,
        createdAt: now,
        updatedAt: now,
        lines: [
          RequisitionLine(
            id: lineId,
            requisitionId: id,
            itemId: item.id,
            quantityRequested: quantity,
            createdAt: now,
            updatedAt: now,
          ),
        ],
      );
      await ctx.requisitions.saveWithLines(requisition);
      return requisition;
    }

    test('numbers follow REQ-<year>-<nnnn> and increment', () async {
      final first = await ctx.requisitions.nextCode();
      expect(first, matches(RegExp(r'^REQ-\d{4}-0001$')));

      await draftWithLine();
      final second = await ctx.requisitions.nextCode();
      expect(second, first.replaceAll('0001', '0002'));
    });

    test('line details join the item so a row can be opened', () async {
      final requisition = await draftWithLine(quantity: 7);

      final lines = await ctx.requisitions.lineDetails(requisition.id);

      expect(lines, hasLength(1));
      expect(lines.single['item_name'], startsWith('Exercise Book'));
      expect(lines.single['quantity_requested'], 7);
      expect(lines.single['quantity_approved'], 0);
      expect(lines.single['quantity_issued'], 0);
    });

    test('draft -> submitted -> approved -> fulfilled', () async {
      final requisition = await draftWithLine(quantity: 12);
      expect(requisition.status, RequisitionStatus.draft);

      final submitted = await ctx.requisitions.submit(requisition.id);
      expect(submitted.status, RequisitionStatus.submitted);

      final approved = await ctx.requisitions.approve(
        requisition.id,
        approvedBy: 'usr_director',
      );
      expect(approved.status, RequisitionStatus.approved);
      expect(approved.approvedBy, 'usr_director');
      // Approving without explicit quantities grants the full request.
      expect(approved.lines.single.quantityApproved, 12);
      expect(approved.totalApproved, 12);

      await ctx.requisitions.recordIssued(
        requisition.id,
        requisition.lines.single.id,
        12,
        issuedBy: 'usr_storekeeper',
      );

      final reloaded = await ctx.requisitions.withLines(requisition.id);
      expect(reloaded!.status, RequisitionStatus.fulfilled);
      expect(reloaded.fulfilledAt, isNotNull);
      expect(reloaded.fulfilledBy, 'usr_storekeeper');
      expect(reloaded.totalIssued, 12);
    });

    test('a partial issue keeps the requisition approved', () async {
      final requisition = await draftWithLine(quantity: 12);
      await ctx.requisitions.submit(requisition.id);
      await ctx.requisitions.approve(
        requisition.id,
        approvedBy: 'usr_director',
      );

      await ctx.requisitions.recordIssued(
        requisition.id,
        requisition.lines.single.id,
        5,
        issuedBy: 'usr_storekeeper',
      );

      final reloaded = await ctx.requisitions.withLines(requisition.id);
      expect(reloaded!.status, RequisitionStatus.approved);
      expect(reloaded.totalIssued, 5);
      expect(reloaded.canFulfil, isTrue);
      expect(reloaded.lines.single.outstanding, 7);
    });

    test('a draft with no lines cannot be submitted', () async {
      final pair = await ctx.givenStoreAndItem();
      final now = DateTime.utc(2026, 4, 1);
      await ctx.requisitions.saveWithLines(
        Requisition(
          id: 'req_empty',
          code: 'REQ-2026-0099',
          department: 'Sciences',
          requestedBy: 'usr_hod',
          requestedAt: now,
          storeId: pair.store.id,
          createdAt: now,
          updatedAt: now,
        ),
      );

      expect(
        () => ctx.requisitions.submit('req_empty'),
        throwsA(isA<StateError>()),
      );
    });

    test('approval cannot exceed what was requested', () async {
      final requisition = await draftWithLine(quantity: 10);
      await ctx.requisitions.submit(requisition.id);

      final approved = await ctx.requisitions.approve(
        requisition.id,
        approvedBy: 'usr_director',
        approvedQuantities: {requisition.lines.single.id: 99},
      );

      expect(approved.lines.single.quantityApproved, 10);
    });

    test('an approval can reduce the quantity', () async {
      final requisition = await draftWithLine(quantity: 10);
      await ctx.requisitions.submit(requisition.id);

      final approved = await ctx.requisitions.approve(
        requisition.id,
        approvedBy: 'usr_director',
        approvedQuantities: {requisition.lines.single.id: 4},
      );

      expect(approved.totalRequested, 10);
      expect(approved.totalApproved, 4);
    });

    test('an unsubmitted requisition cannot be approved or rejected', () async {
      final requisition = await draftWithLine();

      expect(
        () => ctx.requisitions.approve(requisition.id, approvedBy: 'usr_dir'),
        throwsA(isA<StateError>()),
      );
      expect(
        () => ctx.requisitions.reject(requisition.id, rejectedBy: 'usr_dir'),
        throwsA(isA<StateError>()),
      );
    });

    test('rejection records a reason', () async {
      final requisition = await draftWithLine();
      await ctx.requisitions.submit(requisition.id);

      final rejected = await ctx.requisitions.reject(
        requisition.id,
        rejectedBy: 'usr_director',
        reason: 'Not in this quarter\'s budget',
      );

      expect(rejected.status, RequisitionStatus.rejected);
      expect(rejected.rejectionReason, contains('budget'));
    });

    test('a fulfilled requisition can no longer be cancelled', () async {
      final requisition = await draftWithLine(quantity: 3);
      await ctx.requisitions.submit(requisition.id);
      await ctx.requisitions.approve(requisition.id, approvedBy: 'usr_dir');
      await ctx.requisitions.recordIssued(
        requisition.id,
        requisition.lines.single.id,
        3,
        issuedBy: 'usr_sk',
      );

      expect(
        () => ctx.requisitions.cancel(requisition.id),
        throwsA(isA<StateError>()),
      );
    });

    test('the board counts requisitions per status', () async {
      final first = await draftWithLine(quantity: 1);
      await ctx.requisitions.submit(first.id);
      final second = await draftWithLine(quantity: 2);

      final counts = await ctx.requisitions.countsByStatus();

      expect(counts[RequisitionStatus.submitted], 1);
      expect(counts[RequisitionStatus.draft], greaterThanOrEqualTo(1));
      expect(await ctx.requisitions.awaitingApproval(), hasLength(1));
      expect(second.status, RequisitionStatus.draft);
    });

    test(
      'issuedQuantity totals movements already booked against the order',
      () async {
        final requisition = await draftWithLine(quantity: 12);
        await ctx.requisitions.submit(requisition.id);
        await ctx.requisitions.approve(requisition.id, approvedBy: 'usr_dir');

        final store = await ctx.stores.defaultStore();
        final itemId = requisition.lines.single.itemId;
        await ctx.recordMovement(
          type: MovementType.issue,
          itemId: itemId,
          storeId: store!.id,
          quantity: 4,
          requisitionId: requisition.id,
        );

        expect(await ctx.movements.issuedQuantity(requisition.id, itemId), 4);
      },
    );
  });

  group('stock takes', () {
    test('starting a count snapshots the ledger', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 25,
      );

      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );

      expect(take.status, StockTakeStatus.counting);
      expect(take.code, matches(RegExp(r'^STK-\d{4}-001$')));
      expect(take.lines, hasLength(1));
      expect(take.lines.single.systemQuantity, 25);
      expect(take.lines.single.countedQuantity, 25);
      expect(take.hasVariance, isFalse);
    });

    test(
      'an untouched count has no variance and writes no adjustments',
      () async {
        final pair = await ctx.givenStoreAndItem();
        await ctx.recordMovement(
          type: MovementType.receipt,
          itemId: pair.item.id,
          storeId: pair.store.id,
          quantity: 8,
        );
        final take = await ctx.stockTakes.start(
          storeId: pair.store.id,
          createdBy: 'usr_sk',
        );

        final created = await ctx.stockTakes.complete(
          take.id,
          completedBy: 'usr_sk',
        );

        expect(created, isEmpty);
        final reloaded = await ctx.stockTakes.withLines(take.id);
        expect(reloaded!.status, StockTakeStatus.completed);
      },
    );

    test('a shortage writes a negative adjustment movement', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 20,
      );
      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );

      await ctx.stockTakes.setCounted(take.lines.single.id, 17);
      final created = await ctx.stockTakes.complete(
        take.id,
        completedBy: 'usr_sk',
      );

      expect(created, hasLength(1));
      expect(created.single.type, MovementType.adjustment);
      expect(created.single.quantity, -3);
      expect(created.single.reference, take.code);
      expect(created.single.isApproved, isTrue);

      // The ledger now matches the shelf.
      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        17,
      );
    });

    test('a surplus writes a positive adjustment', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 5,
      );
      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );

      await ctx.stockTakes.setCounted(take.lines.single.id, 9);
      await ctx.stockTakes.complete(take.id, completedBy: 'usr_sk');

      expect(
        await ctx.movements.quantityOnHand(pair.item.id, pair.store.id),
        9,
      );
    });

    test('variances report lists only the lines that differ', () async {
      final pair = await ctx.givenStoreAndItem();
      final second = await ctx.givenItem(
        id: 'item_chalk',
        categoryId: 'cat_stationery',
        name: 'Chalk',
      );
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 10,
      );
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: second.id,
        storeId: pair.store.id,
        quantity: 10,
      );

      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );
      final line = take.lines.firstWhere((l) => l.itemId == second.id);
      await ctx.stockTakes.setCounted(line.id, 6);

      final variances = await ctx.stockTakes.lines.variances(take.id);

      expect(variances, hasLength(1));
      expect(variances.single['item_name'], 'Chalk');
      expect(variances.single['variance'], -4);
    });

    test('a completed count is final', () async {
      final pair = await ctx.givenStoreAndItem();
      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );
      await ctx.stockTakes.complete(take.id, completedBy: 'usr_sk');

      expect(
        () => ctx.stockTakes.complete(take.id, completedBy: 'usr_sk'),
        throwsA(isA<StateError>()),
      );
    });

    test('the summary query reports line count and net variance', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 12,
      );
      final take = await ctx.stockTakes.start(
        storeId: pair.store.id,
        createdBy: 'usr_sk',
      );
      await ctx.stockTakes.setCounted(take.lines.single.id, 9);

      final rows = await ctx.stockTakes.listDetailed();

      expect(rows, hasLength(1));
      expect(rows.single['store_name'], 'Main Store');
      expect(rows.single['line_count'], 1);
      expect(rows.single['variance'], -3);
    });
  });
}
