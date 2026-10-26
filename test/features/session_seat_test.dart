// Each sign-in hashes a password with the deliberately slow production
// settings; under a fully parallel suite that can exceed the default 30 s.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'dart:io';

import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:path/path.dart' as p;
import 'package:kontaa/features/auth/cloud_account_repository.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';

/// A tiny PocketBase stand-in: answers by path.
class _FakeServer implements HttpClientAdapter {
  _FakeServer({this.school = 'pb_school_1', this.otherDeviceLive = true});

  final String school;
  bool otherDeviceLive;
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
    final body = options.data is Map ? options.data as Map : const {};
    var status = 200;
    Object? reply = const {};
    switch (options.path) {
      case '/api/collections/users/auth-with-password':
        reply = {
          'token': 'tok-123',
          'record': {
            'id': 'pb_user_1',
            'email': 'keeper@example.com',
            'name': 'Store Keeper',
            'school': school,
            'status': 'active',
            'role': 'storekeeper',
            'client_id': 'local_keeper',
          },
        };
      case '/api/v1/session/start':
        if (otherDeviceLive && body['force'] != true) {
          status = 409;
          reply = {
            'code': 'session_active',
            'message': 'This account is signed in on Office PC.',
            'device': 'Office PC',
          };
        } else {
          reply = {'sessionId': 'sess-new'};
        }
      default:
        if (options.path.startsWith('/api/collections/schools/records')) {
          reply = {'id': school, 'name': 'Test School', 'code': 'TS'};
        }
    }
    return ResponseBody.fromString(
      jsonEncode(reply),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

CloudAccountRepository _repository(
  AppData data,
  _FakeServer server, {
  WorkspaceRegistry? registry,
}) {
  final dio = Dio()..httpClientAdapter = server;
  const config = AppConfig();
  final client = DioClient(config: config, dio: dio);
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
    registry: registry,
  );
}

void main() {
  test(
    'a second computer is offered a take-over, and taking over works',
    () async {
      final data = await AppData.inMemory();
      addTearDown(data.close);
      final server = _FakeServer();
      final repository = _repository(data, server);

      final first = await repository.signIn(
        email: 'keeper@example.com',
        password: 'password123',
      );
      expect(first.isSessionConflict, isTrue);
      expect(first.activeDevice, 'Office PC');
      // Nothing was adopted: no token is stored until the user decides.
      expect(await data.school.setting(AuthStorageKeys.token), isNull);

      final second = await repository.signIn(
        email: 'keeper@example.com',
        password: 'password123',
        takeOver: true,
      );
      expect(second.isSuccess, isTrue, reason: second.message);
      expect(await data.school.setting(AuthStorageKeys.sessionId), 'sess-new');
      final start = server.requests.lastWhere(
        (r) => r.path == '/api/v1/session/start',
      );
      expect(start.headers['Authorization'], 'Bearer tok-123');
    },
  );

  test('a computer holding one school refuses another school', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);
    await data.school.putSetting(AuthStorageKeys.tenantSchoolId, 'pb_school_A');
    final repository = _repository(
      data,
      _FakeServer(school: 'pb_school_B', otherDeviceLive: false),
    );

    final result = await repository.signIn(
      email: 'keeper@example.com',
      password: 'password123',
    );
    expect(result.isSuccess, isFalse);
    expect(result.message, contains("another school's records"));
  });

  test('the first sign-in binds the computer to its school', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);
    final repository = _repository(data, _FakeServer(otherDeviceLive: false));
    final result = await repository.signIn(
      email: 'keeper@example.com',
      password: 'password123',
    );
    expect(result.isSuccess, isTrue, reason: result.message);
    expect(
      await data.school.setting(AuthStorageKeys.tenantSchoolId),
      'pb_school_1',
    );
  });

  group('two schools on one computer', () {
    late Directory dir;
    late WorkspaceRegistry registry;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kontaa_two_schools');
      registry = WorkspaceRegistry(File(p.join(dir.path, 'workspaces.json')));
    });
    tearDown(() => dir.delete(recursive: true));

    Future<AppData> open(Workspace ws) async {
      final data = AppData(
        LocalDatabase.atPath(p.join(dir.path, ws.fileName)),
        workspaceId: ws.id,
      );
      await data.db.open();
      return data;
    }

    test('another school is sent to its own database, not refused', () async {
      // School A already uses this computer.
      final a = await open(await registry.active());
      addTearDown(a.close);
      final first = await _repository(
        a,
        _FakeServer(school: 'pb_school_A', otherDeviceLive: false),
        registry: registry,
      ).signIn(email: 'keeper@example.com', password: 'password123');
      expect(first.isSuccess, isTrue, reason: first.message);
      await a.school.putSetting('marker', 'school A data');

      // Someone from school B signs in on the same computer.
      final serverB = _FakeServer(
        school: 'pb_school_B',
        otherDeviceLive: false,
      );
      final routed = await _repository(
        a,
        serverB,
        registry: registry,
      ).signIn(email: 'keeper@example.com', password: 'password123');
      expect(routed.needsOtherSchool, isTrue);
      final target = (await registry.byId(routed.workspaceId!))!;
      expect(target.fileName, isNot('rssms.db'));
      expect(
        await a.school.setting(AuthStorageKeys.token),
        'tok-123',
        reason: 'school A stays signed in to its own data',
      );

      // The app switches database and signs in again there.
      await registry.setActive(target.id);
      final b = await open(target);
      addTearDown(b.close);
      final done = await _repository(
        b,
        serverB,
        registry: registry,
      ).signIn(email: 'keeper@example.com', password: 'password123');
      expect(done.isSuccess, isTrue, reason: done.message);

      // Nothing of school A is visible in school B's database.
      expect(await b.school.setting('marker'), isNull);
      expect(
        await b.school.setting(AuthStorageKeys.tenantSchoolId),
        'pb_school_B',
      );
      expect(
        await a.school.setting(AuthStorageKeys.tenantSchoolId),
        'pb_school_A',
      );
      expect((await registry.forAccount('keeper@example.com'))!.id, target.id);
    });

    test('a returning school goes straight back to its database', () async {
      final b = await registry.ensureForSchool('pb_school_B', 'B');
      final a = await open(await registry.active());
      addTearDown(a.close);
      await a.school.putSetting(AuthStorageKeys.tenantSchoolId, 'pb_school_A');
      final routed = await _repository(
        a,
        _FakeServer(school: 'pb_school_B', otherDeviceLive: false),
        registry: registry,
      ).signIn(email: 'keeper@example.com', password: 'password123');
      expect(routed.workspaceId, b.id);
    });

    test(
      'an older install belongs to the school that last signed in',
      () async {
        final a = await open(await registry.active());
        addTearDown(a.close);
        // Before this update: no binding, only the last cloud school's id.
        await a.school.putSetting(AuthStorageKeys.schoolId, 'pb_school_A');
        final routed = await _repository(
          a,
          _FakeServer(school: 'pb_school_B', otherDeviceLive: false),
          registry: registry,
        ).signIn(email: 'keeper@example.com', password: 'password123');
        expect(
          routed.needsOtherSchool,
          isTrue,
          reason: 'school B must not take over school A\'s records',
        );
      },
    );
  });
}
