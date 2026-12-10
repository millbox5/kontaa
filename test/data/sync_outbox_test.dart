import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/domain/models/sync.dart';

import '../support/test_context.dart';

void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  group('coalescing', () {
    test('a new record is queued as a create', () async {
      await ctx.givenCategory();

      final batch = await ctx.outbox.nextBatch();
      expect(batch, hasLength(1));
      expect(batch.single.entity, 'categories');
      expect(batch.single.operation, SyncOperation.create);
    });

    test('editing the same record five times still sends one upload', () async {
      final category = await ctx.givenCategory();
      for (var i = 0; i < 5; i++) {
        await ctx.categories.save(
          category.copyWith(
            name: 'Stationery v$i',
            updatedAt: DateTime.utc(2026, 2, 1).add(Duration(minutes: i)),
          ),
        );
      }

      final batch = await ctx.outbox.nextBatch();
      expect(batch, hasLength(1));
      expect(batch.single.operation, SyncOperation.create);
      expect(batch.single.payload['name'], 'Stationery v4');
    });

    test(
      'a record created and deleted before it syncs is dropped entirely',
      () async {
        final category = await ctx.givenCategory();
        await ctx.categories.softDelete(category.id);

        expect(await ctx.outbox.nextBatch(), isEmpty);
      },
    );

    test(
      'create then update then delete coalesces to a single delete',
      () async {
        // Give the record a remote id so the create has already been accepted.
        final category = await ctx.givenCategory();
        await ctx.categories.markSynced(category.id, remoteId: 7);
        await ctx.outbox.clear();

        final synced = (await ctx.categories.findById(category.id))!;
        await ctx.categories.save(synced.copyWith(name: 'Renamed'));
        await ctx.categories.softDelete(category.id);

        final batch = await ctx.outbox.nextBatch();
        expect(batch, hasLength(1));
        expect(batch.single.entity, 'categories');
        expect(batch.single.operation, SyncOperation.delete);
      },
    );

    test('a fresh edit resets the retry counter', () async {
      final category = await ctx.givenCategory();
      final item = (await ctx.outbox.nextBatch()).single;
      await ctx.outbox.markFailed(item.id, 'network down');
      await ctx.outbox.markFailed(item.id, 'network down again');

      // Backoff holds the item out of the batch until its window elapses.
      final now = DateTime.now().toUtc();
      expect(await ctx.outbox.nextBatch(now: now), isEmpty);
      final due = (await ctx.outbox.nextBatch(
        now: now.add(const Duration(minutes: 1)),
      )).single;
      expect(due.attempts, 2);

      await ctx.categories.save(category.copyWith(name: 'Edited offline'));

      final afterEdit = (await ctx.outbox.nextBatch()).single;
      expect(afterEdit.attempts, 0);
      expect(afterEdit.lastError, isNull);
    });
  });

  group('retry bookkeeping', () {
    test('retrying follows a fixed backoff ladder of five attempts', () {
      expect(SyncQueueItem.maxAttempts, 5);
      expect(SyncQueueItem.backoffSeconds, hasLength(5));
      Duration delay(int attempts) => SyncQueueItem(
        id: 'q',
        entity: 'items',
        entityId: 'i',
        operation: SyncOperation.create,
        payload: const {},
        queuedAt: DateTime.utc(2026),
        attempts: attempts,
      ).nextRetryDelay;

      expect(delay(0), const Duration(seconds: 1));
      expect(delay(1), const Duration(seconds: 5));
      expect(delay(2), const Duration(seconds: 30));
      expect(delay(3), const Duration(minutes: 2));
      expect(delay(4), const Duration(minutes: 10));
      // Beyond the ladder it stays at the longest delay.
      expect(delay(9), const Duration(minutes: 10));
    });

    test(
      'markFailed holds an item out of the batch until its window elapses',
      () async {
        await ctx.givenCategory();
        final item = (await ctx.outbox.nextBatch()).single;
        await ctx.outbox.markFailed(item.id, 'boom');

        final now = DateTime.now().toUtc();
        expect(await ctx.outbox.nextBatch(now: now), isEmpty);
        expect(
          await ctx.outbox.nextBatch(now: now.add(const Duration(seconds: 2))),
          hasLength(1),
        );
      },
    );

    test('an item that used up its retries is reported as stuck', () async {
      // Queues two records: the category and the item.
      await ctx.givenItemWithCategory();
      final batch = await ctx.outbox.nextBatch();
      expect(batch, hasLength(2));

      final itemEntry = batch.firstWhere((e) => e.entity == 'items');
      for (var i = 0; i < SyncQueueItem.maxAttempts; i++) {
        await ctx.outbox.markFailed(itemEntry.id, 'attempt $i');
      }

      final stuck = await ctx.outbox.stuckItems();
      expect(stuck.map((e) => e.id), contains(itemEntry.id));
      expect(stuck, hasLength(1));
      expect(stuck.first.isExhausted, isTrue);
    });

    test(
      'retrying all failures clears attempts and returns to pending',
      () async {
        await ctx.givenCategory();
        final item = (await ctx.outbox.nextBatch()).single;
        await ctx.outbox.markFailed(item.id, 'boom');

        final updated = await ctx.outbox.retryAllFailed();
        expect(updated, 1);

        final batch = await ctx.outbox.nextBatch();
        expect(batch.single.attempts, 0);
        expect(batch.single.state, SyncState.pending);
      },
    );

    test('items left in flight by a crash return to pending', () async {
      await ctx.givenCategory();
      final batch = await ctx.outbox.nextBatch();
      await ctx.outbox.markInFlight(batch);

      expect((await ctx.outbox.counts()).syncing, 1);
      expect(await ctx.outbox.nextBatch(), isEmpty);

      final recovered = await ctx.outbox.resetInFlight();

      expect(recovered, 1);
      expect((await ctx.outbox.counts()).pending, 1);
      expect(await ctx.outbox.nextBatch(), hasLength(1));
    });
  });

  group('counts', () {
    test('aggregate by state', () async {
      await ctx.givenStoreAndItem(); // category + item + store
      await ctx.givenItem(id: 'item_two', categoryId: 'cat_stationery');

      final counts = await ctx.outbox.counts();
      expect(counts.pending, 4); // 1 category, 2 items, 1 store
      expect(counts.unsynced, 4);

      final first = (await ctx.outbox.nextBatch()).first;
      await ctx.outbox.markSynced(first.id);

      final after = await ctx.outbox.counts();
      expect(after.pending, 3);
      expect(after.total, 3);
    });

    test(
      'markSynced removes the entry rather than storing a synced row',
      () async {
        await ctx.givenCategory();
        final item = (await ctx.outbox.nextBatch()).single;
        await ctx.outbox.markSynced(item.id);

        expect(await ctx.outbox.nextBatch(), isEmpty);
        // The record itself is untouched.
        expect(
          (await ctx.categories.findById('cat_stationery'))!.name,
          'Stationery',
        );
      },
    );
  });

  group('queue ordering', () {
    test('master data is queued before transactions', () async {
      final pair = await ctx.givenStoreAndItem();
      await ctx.recordMovement(
        type: MovementType.receipt,
        itemId: pair.item.id,
        storeId: pair.store.id,
        quantity: 20,
      );

      final batch = await ctx.outbox.nextBatch();
      final entities = batch.map((e) => e.entity).toList();

      // Priority 0 = master data; stock movements follow other transactions.
      expect(entities.last, 'stock_movements');
      expect(entities.where((e) => e == 'stock_movements'), hasLength(1));
      expect(batch.last.priority, greaterThan(batch.first.priority));
    });

    test(
      'approvals and stock issues sync before issued requisition lines',
      () async {
        final pair = await ctx.givenStoreAndItem();
        final now = DateTime.utc(2026, 1, 1);
        const requisitionId = 'req_sync_order';
        const lineId = 'line_sync_order';
        await ctx.requisitions.save(
          Requisition(
            id: requisitionId,
            code: 'REQ-ORDER',
            department: 'Science',
            requestedBy: 'usr_test',
            requestedAt: now,
            status: RequisitionStatus.submitted,
            storeId: pair.store.id,
            createdAt: now,
            updatedAt: now,
          ),
        );
        final line = RequisitionLine(
          id: lineId,
          requisitionId: requisitionId,
          itemId: pair.item.id,
          quantityRequested: 3,
          quantityApproved: 2,
          createdAt: now,
          updatedAt: now,
        );
        await ctx.requisitions.lines.save(line);
        await ctx.requisitions.approvals.save(
          RequisitionApproval(
            id: RequisitionApproval.idFor(requisitionId, 'approver'),
            requisitionId: requisitionId,
            approverId: 'approver',
            decision: ApprovalDecision.approved,
            decidedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
        await ctx.recordMovement(
          type: MovementType.issue,
          itemId: pair.item.id,
          storeId: pair.store.id,
          quantity: 2,
          requisitionId: requisitionId,
        );
        await ctx.requisitions.lines.save(
          line.copyWith(quantityIssued: 2, updatedAt: now),
        );

        final requisitionChanges = (await ctx.outbox.nextBatch())
            .where(
              (entry) =>
                  entry.entity.startsWith('requisition_') ||
                  entry.entity == 'requisitions' ||
                  entry.entity == 'stock_movements',
            )
            .toList();
        expect(requisitionChanges.map((entry) => entry.entity), [
          'requisitions',
          'requisition_approvals',
          'stock_movements',
          'requisition_lines',
        ]);
        expect(requisitionChanges.map((entry) => entry.priority), [3, 4, 5, 6]);
      },
    );
  });

  group('soft delete', () {
    test('keeps the row but queues a delete', () async {
      final category = await ctx.givenCategory();
      await ctx.categories.markSynced(category.id, remoteId: 3);
      await ctx.outbox.clear();

      await ctx.categories.softDelete(category.id);

      expect(await ctx.categories.findById(category.id), isNull);
      final stillThere = await ctx.categories.findById(
        category.id,
        includeDeleted: true,
      );
      expect(stillThere, isNotNull);
      expect(stillThere!.isDeleted, isTrue);

      final queued = (await ctx.outbox.nextBatch()).single;
      expect(queued.operation, SyncOperation.delete);
      expect(queued.payload['id'], category.id);
    });

    test('restore brings the record back and queues an update', () async {
      final category = await ctx.givenCategory();
      await ctx.categories.markSynced(category.id, remoteId: 3);
      await ctx.outbox.clear();

      await ctx.categories.softDelete(category.id);
      await ctx.categories.restore(category.id);

      expect(await ctx.categories.findById(category.id), isNotNull);
      expect((await ctx.categories.findById(category.id))!.isDeleted, isFalse);

      // create+delete coalesced away, so the only pending work is the revival.
      final queued = await ctx.outbox.nextBatch();
      expect(queued, hasLength(1));
      expect(queued.single.operation, SyncOperation.update);
    });
  });

  group('payloads', () {
    test('local bookkeeping columns are not uploaded', () async {
      final category = await ctx.givenCategory();
      final payload = (await ctx.outbox.nextBatch()).single.payload;

      expect(payload.containsKey('sync_state'), isFalse);
      expect(payload.containsKey('remote_id'), isFalse);
      // Everything the server needs is still there.
      expect(payload['id'], category.id);
      expect(payload['code'], category.code);
      expect(payload['name'], 'Stationery');
    });
  });
}
