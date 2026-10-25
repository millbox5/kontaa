import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

import '../../support/fake_transport.dart';
import '../../support/test_context.dart';

/// A 401 is not a connection problem.
///
/// PocketBase answers `401 Sign in to sync.` when it cannot load an auth record
/// from the bearer token. Retrying with the same credential can never work, so
/// the engine must drop the dead token, keep the queued writes, and tell the
/// person to sign in again instead of claiming to be offline.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
    await ctx.school.putSetting(AuthStorageKeys.token, 'stale-token');
  });

  tearDown(() async {
    await ctx.dispose();
  });

  test('a refused pull is reported as an expired session', () async {
    final transport = FakeTransport()
      ..pullFailure = const ServerException('Sign in to sync.', 401);
    final engine = ctx.engine(transport);

    final result = await engine.run();

    expect(engine.lastServerHealth.sessionExpired, isTrue);
    expect(
      engine.lastServerHealth.reachable,
      isTrue,
      reason: 'the server answered, so this is not an outage',
    );
    expect(result.error, isNotNull);
    expect(
      await ctx.school.setting(AuthStorageKeys.token),
      isNull,
      reason: 'a refused token must not be presented again',
    );
    expect(await ctx.sync.lastPullCursor(), isNull);
  });

  test('the health message names the action that fixes it', () async {
    final transport = FakeTransport()
      ..pullFailure = const ServerException('Sign in to sync.', 401);
    final engine = ctx.engine(transport);

    await engine.run();
    final health = await engine.health();

    expect(health.message, contains('Sign in again'));
  });

  test('a refused push keeps the queued writes pending', () async {
    await ctx.givenCategory();
    final transport = FakeTransport()
      ..pullFailure = const ServerException('Sign in to sync.', 401)
      ..pushFailure = const ServerException('Sign in to sync.', 401);
    final engine = ctx.engine(transport);

    final result = await engine.run();

    final counts = await ctx.outbox.counts();
    expect(counts.pending, 1, reason: 'the write was never sent');
    expect(counts.failed, 0, reason: 'an auth refusal is not a bad record');
    expect(result.failed, 0);
    expect(engine.lastServerHealth.sessionExpired, isTrue);
  });

  test('a refused session is not mistaken for an outage', () async {
    final transport = FakeTransport()
      ..pullFailure = const ServerException('Sign in to sync.', 401);
    final engine = ctx.engine(transport);

    await engine.run();

    expect(engine.lastServerHealth.sessionExpired, isTrue);
    expect(
      engine.lastServerHealth.message,
      isNot('Could not reach the server.'),
    );
  });

  test('a local-only sign-in is told to sign in to the server', () async {
    await ctx.school.removeSetting(AuthStorageKeys.token);
    final transport = FakeTransport()
      ..pullFailure = const ServerException('Sign in to sync.', 401);
    final engine = ctx.engine(transport);

    await engine.run();

    expect(engine.lastServerHealth.sessionExpired, isTrue);
    expect(
      engine.lastServerHealth.message,
      contains('not to the school server'),
      reason: 'there was never a token to expire',
    );
  });

  test('a 500 is still an outage and keeps the token', () async {
    final transport = FakeTransport()..pullFailure = serverBroken;
    final engine = ctx.engine(transport);

    await engine.run();

    expect(engine.lastServerHealth.sessionExpired, isFalse);
    expect(engine.lastServerHealth.reachable, isFalse);
    expect(
      await ctx.school.setting(AuthStorageKeys.token),
      'stale-token',
      reason: 'a server error says nothing about the session',
    );
  });
}
