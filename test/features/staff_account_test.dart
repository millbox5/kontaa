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

/// Captures the requests the repository sends without touching a network.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter({this.status = 200, this.body = const {'id': 'pb_user_1'}});

  final int status;
  final Map<String, Object?> body;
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
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Future<CloudAccountRepository> _repository(
  AppData data,
  _RecordingAdapter adapter,
) async {
  final dio = Dio()..httpClientAdapter = adapter;
  const config = AppConfig();
  final client = DioClient(config: config, dio: dio);
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
  );
}

void main() {
  test('creating a staff account links it to the school', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    await data.school.putSetting(AuthStorageKeys.token, 'admin-token');
    await data.school.putSetting(AuthStorageKeys.schoolId, 'pb_school_1');
    await data.school.putSetting(AuthStorageKeys.email, 'head@example.com');

    final adapter = _RecordingAdapter();
    final repository = await _repository(data, adapter);

    final error = await repository.createStaff(
      fullName: 'Jane Teacher',
      username: 'jane',
      email: 'jane@example.com',
      password: 'password123',
      roleCode: 'storekeeper',
    );

    expect(error, isNull);

    final create = adapter.requests.firstWhere(
      (request) =>
          request.method == 'POST' &&
          request.path == '/api/collections/users/records',
    );
    final body = create.data! as Map<String, Object?>;
    expect(body['school'], 'pb_school_1');
    expect(body['email'], 'jane@example.com');

    final created = await data.users.findOneBy('email', 'jane@example.com');
    expect(created, isNotNull);
    expect(created!.fullName, 'Jane Teacher');
  });

  test('refuses to create staff without a school id', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    await data.school.putSetting(AuthStorageKeys.token, 'admin-token');

    final adapter = _RecordingAdapter();
    final repository = await _repository(data, adapter);

    final error = await repository.createStaff(
      fullName: 'Jane Teacher',
      username: 'jane',
      email: 'jane@example.com',
      password: 'password123',
      roleCode: 'storekeeper',
    );

    expect(error, contains('Sign in with the school account'));
    expect(adapter.requests, isEmpty);
    expect(await data.users.findOneBy('email', 'jane@example.com'), isNull);
  });

  test('explains a rule-refused create instead of showing not found', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    await data.school.putSetting(AuthStorageKeys.token, 'admin-token');
    await data.school.putSetting(AuthStorageKeys.schoolId, 'pb_school_1');

    final adapter = _RecordingAdapter(
      status: 404,
      body: const {
        'status': 404,
        'message': "The requested resource wasn't found.",
      },
    );
    final repository = await _repository(data, adapter);

    final error = await repository.createStaff(
      fullName: 'Jane Teacher',
      username: 'jane',
      email: 'jane@example.com',
      password: 'password123',
      roleCode: 'storekeeper',
    );

    expect(error, contains('Sign out and sign in with the school account'));
    expect(error, isNot(contains('requested resource')));
    expect(await data.users.findOneBy('email', 'jane@example.com'), isNull);
  });
}
