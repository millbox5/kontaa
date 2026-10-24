import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';

import '../../support/fake_transport.dart';

/// The existence probe must never be able to block a sign-in: an unanswerable
/// question is answered "unknown", not "no account".
void main() {
  late _ProbeAdapter adapter;
  late CloudAuthService service;

  setUp(() {
    adapter = _ProbeAdapter();
    service = CloudAuthService(
      client: DioClient(
        config: const AppConfig(),
        dio: Dio()..httpClientAdapter = adapter,
      ),
      config: const AppConfig(),
    );
  });

  test('reports an account the server confirms', () async {
    adapter.answer = (200, {'exists': true});
    expect(
      await service.probeExistingAccount('Bursar@School.test'),
      AccountExistence.exists,
    );
    // Trimmed and lower-cased before it leaves the device.
    expect(adapter.lastBody, {'email': 'bursar@school.test'});
    expect(adapter.lastPath, '/api/rssms/account-exists');
  });

  test('reports no account when the server says so', () async {
    adapter.answer = (200, {'exists': false});
    expect(
      await service.probeExistingAccount('a@b.co'),
      AccountExistence.absent,
    );
  });

  test('a missing route is unknown, not absent', () async {
    adapter.answer = (404, {'message': 'Not Found'});
    expect(
      await service.probeExistingAccount('a@b.co'),
      AccountExistence.unknown,
    );
  });

  test('a body without a boolean is unknown', () async {
    adapter.answer = (200, {'found': 'yes'});
    expect(
      await service.probeExistingAccount('a@b.co'),
      AccountExistence.unknown,
    );
  });

  test('an unreachable server is unknown', () async {
    adapter.failure = networkDown;
    expect(
      await service.probeExistingAccount('a@b.co'),
      AccountExistence.unknown,
    );
  });

  test('a hanging server is cut short', () async {
    adapter.hang = true;
    expect(
      await service.probeExistingAccount('a@b.co'),
      AccountExistence.unknown,
    );
  });

  test('an empty email asks the server nothing', () async {
    expect(await service.probeExistingAccount('   '), AccountExistence.unknown);
    expect(adapter.requests, 0);
  });
}

class _ProbeAdapter implements HttpClientAdapter {
  (int, Map<String, Object?>)? answer;
  AppException? failure;
  bool hang = false;
  int requests = 0;
  String? lastPath;
  Object? lastBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    lastPath = options.path;
    lastBody = options.data;
    if (hang) await Completer<void>().future;
    final thrown = failure;
    if (thrown != null) throw thrown;
    final response = answer ?? (200, const <String, Object?>{});
    return ResponseBody.fromString(
      jsonEncode(response.$2),
      response.$1,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
