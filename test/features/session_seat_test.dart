import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/local/app_data.dart';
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

CloudAccountRepository _repository(AppData data, _FakeServer server) {
  final dio = Dio()..httpClientAdapter = server;
  const config = AppConfig();
  final client = DioClient(config: config, dio: dio);
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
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
}
