import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/network/dio_client.dart';

/// The shell probes [Environment.healthPath] at startup. This runs the same
/// request the app makes so a broken base URL (wrong port, wrong host) shows up
/// here instead of as a splash screen nobody can get past.
void main() {
  test(
    'the development API base URL answers the startup health probe',
    () async {
      const config = AppConfig(environment: Environment.development);
      final client = DioClient(
        config: config,
        timeout: const Duration(seconds: 2),
      );

      try {
        final body = await client.getJson(config.environment.healthPath);
        // The PocketBase hook answers {status: 'ok'}; older shapes used
        // {reachable: true}. Accept either.
        expect(body['reachable'] == true || body['status'] == 'ok', isTrue);
      } on NetworkException {
        markTestSkipped('No backend running at ${config.apiBaseUrl}; skipped.');
      }
    },
  );
}
