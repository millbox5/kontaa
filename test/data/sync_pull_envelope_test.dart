import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/enums.dart';

import '../support/fake_transport.dart';
import '../support/test_context.dart';

/// The school server wraps each pulled record in the queue envelope it stores
/// it in — `{entity, id, operation, queuedAt, payload}`. The client used to
/// treat that envelope as the row itself, which bound the nested `payload`
/// map as a SQL argument and crashed the sync run. These tests pin the unwrap.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() => ctx.dispose());

  test('pull applies records wrapped in the server queue envelope', () async {
    final setup = await ctx.givenStoreAndItem();
    final movement = await ctx.recordMovement(
      type: MovementType.receipt,
      itemId: setup.item.id,
      storeId: setup.store.id,
      quantity: 10,
    );

    // Keep the push phase idle so the pull is the only thing under test.
    await ctx.outbox.discardFor('stock_movements', movement.id);

    final payload = ctx.movements.remotePayload(movement);
    final transport = FakeTransport()
      ..pullPages.add(
        PullPage(
          records: {
            'stock_movements': [
              {
                'entity': 'stock_movements',
                'id': movement.id,
                'operation': 'update',
                'queuedAt': movement.occurredAt.toIso8601String(),
                'payload': {...payload, 'quantity': 25},
              },
            ],
          },
          cursor: '2026-06-01 00:00:00.000Z|cursor',
        ),
      );

    final result = await ctx.engine(transport).run();

    expect(result.error, isNull);
    expect(result.pulled, 1);

    final applied = await ctx.movements.findById(movement.id);
    expect(applied, isNotNull);
    expect(applied!.quantity, 25, reason: 'the server copy should win');
  });

  test('pull still applies a flat row with no envelope', () async {
    final setup = await ctx.givenStoreAndItem();
    final movement = await ctx.recordMovement(
      type: MovementType.receipt,
      itemId: setup.item.id,
      storeId: setup.store.id,
      quantity: 10,
    );

    await ctx.outbox.discardFor('stock_movements', movement.id);

    final payload = ctx.movements.remotePayload(movement);
    final transport = FakeTransport()
      ..pullPages.add(
        PullPage(
          records: {
            'stock_movements': [
              {...payload, 'quantity': 7},
            ],
          },
          cursor: '2026-06-01 00:00:00.000Z|cursor',
        ),
      );

    final result = await ctx.engine(transport).run();

    expect(result.error, isNull);
    expect(result.pulled, 1);

    final applied = await ctx.movements.findById(movement.id);
    expect(applied!.quantity, 7);
  });
}
