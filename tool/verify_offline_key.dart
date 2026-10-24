// Verifies real keys issued by tools/rssms-license against the app's own
// offline codec. Run with:
//
//   dart run tool/verify_offline_key.dart
//
// Kept as a plain script rather than a test so it can be run on a whim
// without a device or a test harness.
//
// ignore_for_file: avoid_print — this is a terminal tool; print is the point.
import 'dart:io';

import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/offline_licence.dart';

Future<void> main(List<String> args) async {
  final publicKeyPem = File('assets/keys/public.pem').readAsStringSync();
  final codec = OfflineLicenceCodec(publicKeyPem: publicKeyPem);

  var failures = 0;

  Future<void> expect(
    String label,
    String path, {
    bool? valid,
    LicenceKeyError? error,
    String? schoolName,
    String? plan,
    int? seats,
    bool lifetime = false,
    String? expectedSchoolCode,
  }) async {
    final file = File(path);
    if (!file.existsSync()) {
      print('FAIL  $label — $path is missing. Reissue it with rssms-license.');
      failures++;
      return;
    }
    final result = await codec.read(
      file.readAsStringSync().trim(),
      expectedSchoolCode: expectedSchoolCode,
    );

    final problems = <String>[];
    if (valid != null && result.isValid != valid) {
      problems.add(
        result.isValid
            ? 'was accepted, should have been refused'
            : 'was refused (${result.error}), should have been accepted',
      );
    }
    if (error != null && result.error != error) {
      problems.add('error was ${result.error}, expected $error');
    }
    if (result.isValid) {
      final payload = result.payload!;
      if (schoolName != null && payload.schoolName != schoolName) {
        problems.add('school was ${payload.schoolName}, expected $schoolName');
      }
      if (plan != null && payload.plan.storageKey != plan) {
        problems.add('plan was ${payload.plan.storageKey}, expected $plan');
      }
      if (seats != null && payload.seats != seats) {
        problems.add('seats was ${payload.seats}, expected $seats');
      }
      if (lifetime && !payload.isLifetime) {
        problems.add(
          'was not treated as lifetime (label="${payload.durationLabel}")',
        );
      }
    }

    if (problems.isEmpty) {
      final detail = result.isValid
          ? '${result.payload!.schoolName} / ${result.payload!.plan.storageKey} / '
                '${result.payload!.isLifetime ? 'lifetime' : result.payload!.expiresAt.toIso8601String()}'
          : '${result.error}';
      print('PASS  $label — $detail');
    } else {
      print('FAIL  $label — ${problems.join('; ')}');
      failures++;
    }
  }

  await expect(
    'ordinary key',
    '/tmp/ok.key',
    valid: true,
    schoolName: 'École Primaire de Kigali',
    plan: 'premium',
    seats: 12,
  );
  await expect(
    'lifetime key',
    '/tmp/lifetime.key',
    valid: true,
    lifetime: true,
  );
  await expect(
    'key issued to another school',
    '/tmp/ok.key',
    valid: false,
    error: LicenceKeyError.wrongSchool,
    expectedSchoolCode: 'SOMEONE-ELSE',
  );
  await expect(
    'tampered key (seats raised, signature untouched)',
    '/tmp/forge.key',
    valid: false,
    error: LicenceKeyError.badSignature,
  );
  await expect(
    'garbage input',
    '/tmp/garbage.key',
    valid: false,
    error: LicenceKeyError.malformed,
  );
  await expect('empty input', '/tmp/empty.key', valid: false);

  print(
    failures == 0
        ? '\nAll offline licence checks behaved as expected.'
        : '\n$failures check(s) failed.',
  );
  if (failures > 0) exitCode = 1;
}
