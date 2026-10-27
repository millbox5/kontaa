import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';

import '../../support/fake_transport.dart';
import '../../support/test_context.dart';

/// A fresh device pulls the whole school in `updated` order, so a record can
/// arrive before the parent it points at (a category edited after its items
/// were created). Such a record must wait for its parent, not be dropped while
/// the cursor moves past it for good.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  const t1 = '2026-01-01T00:00:00.000Z';
  const t2 = '2026-02-01T00:00:00.000Z';

  Map<String, Object?> category() => {
    'id': 'cat_lab',
    'code': 'CAT-LAB',
    'name': 'Science Lab',
    'created_at': t1,
    'updated_at': t2,
  };

  Map<String, Object?> item() => {
    'id': 'item_coats',
    'code': 'ITM-COATS',
    'name': 'Lab coats',
    'category_id': 'cat_lab',
    'unit': 'piece',
    'unit_cost': 8500,
    'reorder_level': 10,
    'reorder_quantity': 30,
    'created_at': t1,
    'updated_at': t1,
  };

  test('a child that arrives a page before its parent is kept', () async {
    final transport = FakeTransport()
      ..pullPages.addAll([
        PullPage(
          records: {
            'items': [item()],
          },
          cursor: '$t1|item_coats',
          hasMore: true,
        ),
        PullPage(
          records: {
            'categories': [category()],
          },
          cursor: '$t2|cat_lab',
        ),
      ]);
    final engine = ctx.engine(transport);

    await engine.run();

    expect(await ctx.categories.findById('cat_lab'), isNotNull);
    expect(
      (await ctx.items.findById('item_coats'))?.name,
      'Lab coats',
      reason: 'the item must be applied once its category has landed',
    );
  });

  test('a child whose parent never comes is retried on the next run', () async {
    final transport = FakeTransport()
      ..pullPages.add(
        PullPage(
          records: {
            'items': [item()],
          },
          cursor: '$t1|item_coats',
        ),
      );
    final engine = ctx.engine(transport);

    await engine.run();
    expect(await ctx.items.findById('item_coats'), isNull);

    // The parent shows up later, after the cursor has already moved on.
    transport.pullPages.add(
      PullPage(
        records: {
          'categories': [category()],
        },
        cursor: '$t2|cat_lab',
      ),
    );
    await engine.run();

    expect((await ctx.items.findById('item_coats'))?.name, 'Lab coats');
  });

  test('re-downloading everything rewinds the cursor', () async {
    final transport = FakeTransport();
    final engine = ctx.engine(transport);
    await ctx.sync.setPullCursor('$t2|cat_lab');

    await engine.redownloadEverything();

    expect(transport.pullRequests.last.since, isNull);
  });
}
