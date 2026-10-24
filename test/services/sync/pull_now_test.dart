import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';

import '../../support/fake_transport.dart';
import '../../support/test_context.dart';

/// The `pullNow` seam the realtime layer and post-sign-in refresh use: it must
/// share the engine's single-flight gate and never break the cursor when the
/// network fails.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  test('reachability is learned from traffic, not a dedicated probe', () async {
    final transport = FakeTransport();
    final engine = ctx.engine(transport);

    expect(engine.lastServerHealth.checked, isFalse);
    await engine.run();
    expect(engine.lastServerHealth.reachable, isTrue);

    final health = await engine.health();
    expect(health.isOnline, isTrue);
  });

  test('pullNow shares the single-flight gate with run', () async {
    final transport = FakeTransport();
    final engine = ctx.engine(transport);

    final pulled = await Future.wait([
      engine.run().then((_) => 0),
      engine.pullNow(),
    ]);

    expect(pulled.last, 0, reason: 'the gate was held by run()');
    expect(transport.pullRequests, hasLength(1));
  });

  test(
    'a failed pull keeps the cursor and marks the server unreachable',
    () async {
      final transport = FakeTransport()..pullFailure = networkDown;
      final engine = ctx.engine(transport);

      await engine.run();
      final pulled = await engine.pullNow();

      expect(pulled, 0);
      expect(engine.lastServerHealth.checked, isTrue);
      expect(engine.lastServerHealth.reachable, isFalse);
      expect(await ctx.sync.lastPullCursor(), isNull);
    },
  );

  test('pullNow applies remote rows and returns the applied count', () async {
    final transport = FakeTransport()
      ..pullPages.add(
        const PullPage(
          records: {
            'categories': [
              {
                'id': 'cat_remote',
                'code': 'CRT-9',
                'name': 'Remote category',
                'created_at': '2026-01-01T00:00:00.000Z',
                'updated_at': '2026-01-01T00:00:00.000Z',
              },
            ],
          },
          cursor: '2026-01-01T00:00:00.000Z|cat_remote',
          serverVersion: '1.0.0',
        ),
      );
    final engine = ctx.engine(transport);

    final pulled = await engine.pullNow();

    expect(pulled, 1);
    expect(
      (await ctx.categories.findById('cat_remote'))!.name,
      'Remote category',
    );
    expect(engine.lastServerHealth.reachable, isTrue);
  });
}
