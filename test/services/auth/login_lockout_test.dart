// Password hashing uses the slow production settings.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/services/auth/auth_service.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late AppData data;
  late AuthService auth;

  setUp(() async {
    data = await AppData.inMemory();
    auth = AuthService(data);
    final created = await auth.createFirstAdministrator(
      schoolName: 'Test School',
      fullName: 'Admin Person',
      username: 'admin',
      password: 'correct-horse-1',
    );
    expect(created.isSuccess, isTrue);
  });

  tearDown(() => data.close());

  test('five wrong passwords pause sign-in, even with the right one', () async {
    for (var i = 0; i < AuthService.freeAttempts; i++) {
      final r = await auth.signIn(username: 'admin', password: 'wrong');
      expect(r.isSuccess, isFalse);
    }
    final blocked = await auth.signIn(
      username: 'admin',
      password: 'correct-horse-1',
    );
    expect(blocked.isSuccess, isFalse);
    expect(blocked.message, contains('Too many wrong passwords'));
  });

  test('the pause ends, and a good sign-in clears the count', () async {
    for (var i = 0; i < AuthService.freeAttempts; i++) {
      await auth.signIn(username: 'admin', password: 'wrong');
    }
    // Wind the clock forward by rewriting the stored pause.
    await data.school.putSetting(
      '${AuthStorageKeys.failedLoginPrefix}admin',
      jsonEncode({
        'count': AuthService.freeAttempts,
        'until': DateTime.now()
            .toUtc()
            .subtract(const Duration(seconds: 1))
            .toIso8601String(),
      }),
    );
    final ok = await auth.signIn(
      username: 'admin',
      password: 'correct-horse-1',
    );
    expect(ok.isSuccess, isTrue);
    expect(
      await data.school.setting('${AuthStorageKeys.failedLoginPrefix}admin'),
      isNull,
    );
  });

  test('warns when only a couple of attempts are left', () async {
    String? last;
    for (var i = 0; i < AuthService.freeAttempts - 2; i++) {
      last = (await auth.signIn(username: 'admin', password: 'x')).message;
    }
    expect(last, contains('2 attempts left'));
  });

  test('unknown usernames count too, so names cannot be probed', () async {
    for (var i = 0; i < AuthService.freeAttempts; i++) {
      await auth.signIn(username: 'nobody', password: 'x');
    }
    final r = await auth.signIn(username: 'nobody', password: 'x');
    expect(r.message, contains('Too many wrong passwords'));
  });

  test('a session conflict carries the other device', () {
    const result = AuthResult.sessionConflict(
      'This account is signed in on Office PC.',
      device: 'Office PC',
    );
    expect(result.isSuccess, isFalse);
    expect(result.isSessionConflict, isTrue);
    expect(result.activeDevice, 'Office PC');
  });
}
