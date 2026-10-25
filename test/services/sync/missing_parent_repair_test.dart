import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/models/requisition.dart';

import '../../support/fake_transport.dart';
import '../../support/test_context.dart';

/// A database restored from the MySQL backend carries master data marked
/// `synced` with numeric remote ids, but PocketBase has never seen those rows.
/// Children then fail with "has not reached the server yet" until their retry
/// budget runs out. The engine must queue the missing parents itself.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  /// A requisition plus one line, with the line's queue entry already
  /// exhausted — the exact state a failed installation reaches.
  Future<String> givenExhaustedLine(String itemId) async {
    final now = DateTime.utc(2026, 4, 1);
    const reqId = 'req_legacy_item';
    const lineId = 'line_legacy_item';

    await ctx.requisitions.saveWithLines(
      Requisition(
        id: reqId,
        code: 'REQ-2026-0701',
        department: 'Sciences',
        requestedBy: 'usr_hod',
        requestedAt: now,
        storeId: 'store_main',
        createdAt: now,
        updatedAt: now,
        lines: [
          RequisitionLine(
            id: lineId,
            requisitionId: reqId,
            itemId: itemId,
            quantityRequested: 3,
            createdAt: now,
            updatedAt: now,
          ),
        ],
      ),
    );

    final db = await ctx.db.database;
    await db.update(
      'sync_queue',
      {
        'state': 'failed',
        'attempts': 5,
        'last_error': 'The item has not reached the server yet.',
      },
      where: 'entity = ? AND entity_id = ?',
      whereArgs: ['requisition_lines', lineId],
    );
    return lineId;
  }

  /// The queue uses wall-clock backoff; skip the wait so the test stays fast.
  Future<void> expireBackoff() async {
    final db = await ctx.db.database;
    await db.update(
      'sync_queue',
      {'next_retry_at': null},
      where: 'next_retry_at IS NOT NULL',
    );
  }

  test('a stuck child revives the parent PocketBase never received', () async {
    final pair = await ctx.givenStoreAndItem();
    final item = pair.item;

    // The legacy state: synced, with the old MySQL row id.
    await ctx.outbox.clear();
    await ctx.categories.markSynced(item.categoryId, remoteId: 368461263);
    await ctx.items.markSynced(item.id, remoteId: 674518970);

    final lineId = await givenExhaustedLine(item.id);

    final transport = FakeTransport()
      ..rejectionReason = 'The item has not reached the server yet.';
    transport.pushOutcome = (queued) {
      if (queued.entity == 'requisition_lines' &&
          !transport.stored.containsKey('items:${queued.payload['item_id']}')) {
        return PushOutcome.rejected;
      }
      return PushOutcome.accepted;
    };

    await ctx.engine(transport).run();

    expect((await ctx.outbox.counts()).total, 0);
    expect(transport.stored, contains('items:${item.id}'));
    expect(transport.stored, contains('requisition_lines:$lineId'));
    // The revived parent travels with the child in the same batch.
    expect(
      transport.pushBatches.expand((batch) => batch).map((item) => item.entity),
      containsAll(<String>['items', 'requisition_lines']),
    );
  });

  test('the repair walks up until every parent has landed', () async {
    final pair = await ctx.givenStoreAndItem();
    final item = pair.item;

    await ctx.outbox.clear();
    await ctx.categories.markSynced(item.categoryId, remoteId: 368461263);
    await ctx.items.markSynced(item.id, remoteId: 674518970);

    final lineId = await givenExhaustedLine(item.id);

    final transport = FakeTransport()
      ..rejectionReason = 'The item has not reached the server yet.';
    transport.pushOutcome = (queued) {
      if (queued.entity == 'items' &&
          !transport.stored.containsKey(
            'categories:${queued.payload['category_id']}',
          )) {
        return PushOutcome.rejected;
      }
      if (queued.entity == 'requisition_lines' &&
          !transport.stored.containsKey('items:${queued.payload['item_id']}')) {
        return PushOutcome.rejected;
      }
      return PushOutcome.accepted;
    };

    final engine = ctx.engine(transport);
    var runs = 0;
    while ((await ctx.outbox.counts()).total > 0 && runs < 5) {
      await engine.run();
      runs++;
      await expireBackoff();
    }

    expect(runs, lessThanOrEqualTo(4));
    expect((await ctx.outbox.counts()).total, 0);
    expect(transport.stored, contains('categories:${item.categoryId}'));
    expect(transport.stored, contains('items:${item.id}'));
    expect(transport.stored, contains('requisition_lines:$lineId'));
  });
}
