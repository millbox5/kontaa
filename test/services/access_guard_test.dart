import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/features/access/access_providers.dart';
import 'package:kontaa/services/access/access_guard.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

/// Answers /api/v1/auth/me with [me].
class _MeServer implements HttpClientAdapter {
  Map<String, Object?> me = {'authenticated': false};
  Map<String, Object?> access = {'paused': true};
  Duration delay = Duration.zero;
  bool offline = false;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (offline) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(options.path.endsWith('/app/access') ? access : me),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

class _MemoryStore implements AccessStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);
}

Map<String, Object?> _me({
  String email = 'bursar@school.rw',
  String id = 'u1',
  bool deactivated = false,
  String scope = '',
  String reason = '',
}) => {
  'authenticated': true,
  'account': {'id': id, 'email': email, 'school': 'GSK01'},
  'deactivated': deactivated,
  'deactivatedReason': reason,
  'deactivatedScope': scope,
};

void main() {
  late _MeServer server;
  late _MemoryStore store;
  late AccessRepository repository;

  setUp(() {
    server = _MeServer();
    store = _MemoryStore()..values[AuthStorageKeys.token] = 'tok';
    final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
      ..httpClientAdapter = server;
    repository = AccessRepository(
      client: DioClient(config: const AppConfig(), dio: dio),
      store: store,
    );
  });

  test('a paused school locks everyone and survives a restart', () async {
    server.me = _me(
      deactivated: true,
      scope: 'school',
      reason: "Your school's access has been paused.",
    );
    final (result, blocks) = await repository.check();
    expect(result, AccessCheck.blocked);
    expect(blocks.blockFor(email: 'someone.else@school.rw'), isNotNull);
    expect(server.requests.single.headers['Authorization'], 'Bearer tok');

    // Offline after a restart: the stored block still applies.
    server.offline = true;
    final (offlineResult, kept) = await repository.check();
    expect(offlineResult, AccessCheck.unknown);
    expect(kept.school?.title, "Your school's access is paused");
    expect((await repository.stored()).school, isNotNull);
  });

  test('a deactivated account locks only that person', () async {
    server.me = _me(
      deactivated: true,
      scope: 'account',
      email: 'Bursar@School.rw',
    );
    final (result, blocks) = await repository.check();
    expect(result, AccessCheck.blocked);
    expect(blocks.blockFor(email: 'bursar@school.rw'), isNotNull);
    expect(blocks.blockFor(userId: 'u1'), isNotNull);
    expect(blocks.blockFor(email: 'head@school.rw', userId: 'u2'), isNull);
  });

  test(
    'restoring access clears the lock for that person and the school',
    () async {
      server.me = _me(deactivated: true, scope: 'school');
      await repository.check();
      server.me = _me();
      final (result, blocks) = await repository.check();
      expect(result, AccessCheck.allowed);
      expect(blocks.isEmpty, isTrue);
      expect(store.values.containsKey(AccessRepository.storageKey), isFalse);
    },
  );

  test("one person's all-clear does not lift a colleague's block", () async {
    server.me = _me(
      deactivated: true,
      scope: 'account',
      email: 'a@s.rw',
      id: 'a',
    );
    await repository.check();
    server.me = _me(email: 'b@s.rw', id: 'b');
    final (_, blocks) = await repository.check();
    expect(blocks.blockFor(email: 'a@s.rw'), isNotNull);
    expect(blocks.blockFor(email: 'b@s.rw'), isNull);
  });

  test('no token or an unknown session keeps what was known', () async {
    server.me = _me(deactivated: true, scope: 'account');
    await repository.check();

    // An account block cannot be checked without the person's sign-in.
    server.me = {'authenticated': false};
    expect((await repository.check()).$1, AccessCheck.unknown);
    expect((await repository.stored()).blockFor(userId: 'u1'), isNotNull);

    store.values.remove(AuthStorageKeys.token);
    final requests = server.requests.length;
    expect((await repository.check()).$1, AccessCheck.unknown);
    expect(server.requests.length, requests);
  });

  test('offline while paused stays locked', () async {
    server.me = _me(deactivated: true, scope: 'school');
    await repository.check();
    server.offline = true;
    store.values.remove(AuthStorageKeys.token);
    expect((await repository.check()).$1, AccessCheck.unknown);
    expect((await repository.stored()).school, isNotNull);
  });

  test('older servers without a scope are read from the sentence', () async {
    server.me = _me(
      deactivated: true,
      reason:
          "Your school's access has been paused. Please contact your supplier.",
    );
    final (_, blocks) = await repository.check();
    expect(blocks.school, isNotNull);
  });

  test(
    'a resumed school unlocks on Check again even without a sign-in',
    () async {
      server.me = _me(deactivated: true, scope: 'school');
      await repository.check();
      store.values.remove(AuthStorageKeys.token);

      server.access = {'paused': true};
      expect((await repository.check()).$1, AccessCheck.blocked);
      expect(server.requests.last.queryParameters['school'], 'GSK01');

      server.access = {'paused': false};
      final (result, blocks) = await repository.check();
      expect(result, AccessCheck.allowed);
      expect(blocks.isEmpty, isTrue);
    },
  );

  test(
    'Check again during a timed check shares its answer and unlocks',
    () async {
      server.me = _me(deactivated: true, scope: 'account');
      await repository.check();
      server.me = _me();
      server.delay = const Duration(milliseconds: 50);

      var unlocked = 0;
      final controller = AccessGuardController(
        () async => repository,
        onUnlocked: () async => unlocked++,
      );
      addTearDown(controller.dispose);
      // The constructor's own start-up check is still waiting on the server.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final result = await controller.checkNow();
      expect(result, AccessCheck.allowed);
      expect(controller.state.isEmpty, isTrue);
      expect(unlocked, 1);
      expect(server.requests.where((r) => r.path.endsWith('/me')).length, 2);
    },
  );
}
