import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';

import '../support/fake_transport.dart';
import '../support/test_context.dart';

/// Pulls must never trip SQLite's foreign keys.
///
/// Two real-world shapes are pinned here:
///  * the server's copy of a record collides with a *different* local id on a
///    unique column (`code`) — a plain REPLACE would delete the local row and
///    orphan the children pointing at it;
///  * a page lists children before parents — an item applied before its
///    category would violate `items.category_id`.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() => ctx.dispose());

  test(
    'a server row that clashes on code adopts its id instead of orphaning children',
    () async {
      final setup = await ctx.givenStoreAndItem();
      final localCategory = (await ctx.categories.findById(
        (await ctx.items.findById(setup.item.id))!.categoryId,
      ))!;

      // Server holds a different category that happens to share the code, with
      // a newer timestamp, so the pull is allowed to win.
      final transport = FakeTransport()
        ..pullPages.add(
          PullPage(
            records: {
              'categories': [
                {
                  'id': 'cat_server',
                  'code': localCategory.code,
                  'name': 'Food',
                  'description': '',
                  'icon_name': null,
                  'is_active': 1,
                  'created_at': '2026-01-01T00:00:00Z',
                  'updated_at': '2026-06-01T00:00:00Z',
                  'deleted_at': null,
                },
              ],
            },
            cursor: '2026-06-01 00:00:00.000Z|cursor',
          ),
        );

      final result = await ctx.engine(transport).run();

      expect(result.error, isNull);
      expect(result.pulled, 1);

      final adopted = await ctx.categories.findById('cat_server');
      expect(
        adopted,
        isNotNull,
        reason: 'the server copy should exist locally',
      );
      expect(adopted!.name, 'Food');

      final item = await ctx.items.findById(setup.item.id);
      expect(item, isNotNull, reason: 'the item must survive the id swap');
      expect(
        item!.categoryId,
        'cat_server',
        reason: 'children must be repointed, not orphaned',
      );
    },
  );

  test('a page that lists children before parents still applies', () async {
    final serverCategory = <String, Object?>{
      'id': 'cat_srv',
      'code': 'CAT-9001',
      'name': 'Lab',
      'description': '',
      'icon_name': null,
      'is_active': 1,
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-06-01T00:00:00Z',
      'deleted_at': null,
    };
    final serverItem = <String, Object?>{
      'id': 'item_srv',
      'code': 'ITM-9001',
      'name': 'Microscope',
      'category_id': 'cat_srv',
      'description': '',
      'barcode': null,
      'unit': 'piece',
      'reorder_level': 0,
      'reorder_quantity': 0,
      'unit_cost': 0.0,
      'supplier_id': null,
      'is_active': 1,
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-06-01T00:00:00Z',
      'deleted_at': null,
    };

    final transport = FakeTransport()
      ..pullPages.add(
        PullPage(
          // Children first on purpose: the engine must reorder, not trust the
          // server's key order.
          records: {
            'items': [serverItem],
            'categories': [serverCategory],
          },
          cursor: '2026-06-01 00:00:00.000Z|cursor',
        ),
      );

    final result = await ctx.engine(transport).run();

    expect(result.error, isNull);
    expect(result.pulled, 2);

    final item = await ctx.items.findById('item_srv');
    expect(item, isNotNull);
    expect(item!.categoryId, 'cat_srv');
    expect(await ctx.categories.findById('cat_srv'), isNotNull);
  });
}
