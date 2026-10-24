import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';

import '../support/fake_transport.dart';
import '../support/test_context.dart';

/// A returning user signs back in on a machine that already holds their data,
/// and the pull is the only thing that runs. It must never duplicate a row, and
/// it must never swallow an edit this machine made after the server's copy.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() => ctx.dispose());

  test(
    'a pull adopts the server copy without duplicating the record',
    () async {
      final category = await ctx.givenCategory();
      final item = await ctx.givenItem(
        categoryId: category.id,
        name: 'Exercise Book',
      );
      await ctx.items.save(item.copyWith(name: 'Exercise Book 4x96'));

      final transport = FakeTransport()
        ..pullPages.add(
          PullPage(
            records: {
              'items': [
                {
                  ...ctx.items.remotePayload(item),
                  'name': 'Exercise Book (server copy)',
                },
              ],
            },
            cursor: '2026-06-01 00:00:00.000Z|cursor',
          ),
        );

      expect(await ctx.engine(transport).pullNow(), 1);
      expect(transport.pushBatches, isEmpty, reason: 'a pull must not push');

      final rows = await ctx.items.byCategory(category.id);
      expect(
        rows,
        hasLength(1),
        reason: 'the same id adopts, never duplicates',
      );
      expect(rows.single.name, 'Exercise Book (server copy)');
      // The queued change was older than the server's copy, so it is spent.
      expect(await ctx.outbox.forRecord('items', item.id), isNull);
    },
  );

  test(
    'a newer local edit survives the pull as a conflict, not as silence',
    () async {
      final category = await ctx.givenCategory();
      final item = await ctx.givenItem(
        categoryId: category.id,
        name: 'Exercise Book',
      );
      await ctx.items.save(
        item.copyWith(
          name: 'Exercise Book 4x96',
          updatedAt: DateTime.utc(2026, 6, 30),
        ),
      );

      final transport = FakeTransport()
        ..pullPages.add(
          PullPage(
            records: {
              'items': [ctx.items.remotePayload(item)],
            },
            cursor: '2026-07-01 00:00:00.000Z|cursor',
          ),
        );

      // Nothing is applied over a newer local record, so the count stays at zero.
      expect(await ctx.engine(transport).pullNow(), 0);

      final kept = await ctx.items.findById(item.id);
      expect(kept!.name, 'Exercise Book 4x96');
      final queued = await ctx.outbox.forRecord('items', item.id);
      expect(queued, isNotNull);
      expect(queued!.state, SyncState.conflict);
      expect(
        queued.payload['name'],
        'Exercise Book 4x96',
        reason: 'the push will replay what this machine changed',
      );

      final conflicts = await ctx.sync.openConflicts();
      expect(conflicts, hasLength(1));
      expect(conflicts.single.entity, 'items');
    },
  );

  test('a pull brings in a record this machine never had', () async {
    await ctx.givenCategory();
    final remote = await ctx.givenCategory(
      id: 'cat_remote',
      name: 'Cleaning Supplies',
    );
    await ctx.outbox.discardFor('categories', remote.id);

    final transport = FakeTransport()
      ..pullPages.add(
        PullPage(
          records: {
            'categories': [ctx.categories.remotePayload(remote)],
          },
          cursor: '2026-06-01 00:00:00.000Z|cursor',
        ),
      );

    expect(await ctx.engine(transport).pullNow(), 1);
    final arrived = await ctx.categories.findById('cat_remote');
    expect(arrived, isA<Category>());
    expect(arrived!.name, 'Cleaning Supplies');
  });
}
