import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/services/backup/kontaa_backup.dart';

void main() {
  group('KontaaBackup', () {
    late AppData data;

    setUp(() async {
      data = await AppData.inMemory();
      final db = await data.db.database;
      final now = DateTime.utc(2026).toIso8601String();
      await db.insert('school', {
        'id': 'school-1',
        'name': 'Original School',
        'code': 'SCH-1',
        'type': 'primary',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('app_settings', {
        'key': 'access_token',
        'value': 'device-local-token',
        'updated_at': now,
      });
      await db.insert('app_settings', {
        'key': 'auth.cloud.token',
        'value': 'current-login-token',
        'updated_at': now,
      });
      await db.insert('install', {
        'id': 1,
        'install_id': 'local-install',
        'machine_id': 'local-machine',
        'created_at': now,
      });
    });

    tearDown(() => data.close());

    test(
      'encrypts business records and restores without device settings',
      () async {
        final db = await data.db.database;
        final role = (await db.query('roles', limit: 1)).single;
        await db.insert('users', {
          'id': 'user-1',
          'username': 'admin',
          'full_name': 'School Admin',
          'role_id': role['id'],
          'password_hash': 'do-not-export-hash',
          'password_salt': 'do-not-export-salt',
          'created_at': DateTime.utc(2026).toIso8601String(),
          'updated_at': DateTime.utc(2026).toIso8601String(),
        });
        await db.insert('sync_queue', {
          'id': 'user-change',
          'entity': 'users',
          'entity_id': 'user-1',
          'operation': 'create',
          'payload': '{"password_hash":"secret"}',
          'queued_at': DateTime.utc(2026).toIso8601String(),
        });
        final bytes = await KontaaBackup.create(data, 'a strong passphrase');

        expect(String.fromCharCodes(bytes), isNot(contains('Original School')));
        await db.update(
          'school',
          {'name': 'Changed School'},
          where: 'id = ?',
          whereArgs: ['school-1'],
        );
        final summary = await KontaaBackup.restore(
          data,
          bytes,
          'a strong passphrase',
        );

        expect((await db.query('school')).single['name'], 'Original School');
        expect(
          (await db.query('app_settings')).single['value'],
          'device-local-token',
        );
        expect(
          await db.query(
            'app_settings',
            where: 'key = ?',
            whereArgs: ['auth.cloud.token'],
          ),
          isEmpty,
        );
        expect(
          (await db.query('install')).single['install_id'],
          'local-install',
        );
        final restoredUser = (await db.query('users')).single;
        expect(restoredUser['full_name'], 'School Admin');
        expect(restoredUser['password_hash'], isNull);
        expect(restoredUser['password_salt'], isNull);
        expect(await db.query('sync_queue'), isEmpty);
        expect(summary.schoolName, 'Original School');
      },
    );

    test('rejects a wrong passphrase before changing records', () async {
      final bytes = await KontaaBackup.create(data, 'a strong passphrase');
      final db = await data.db.database;

      await expectLater(
        KontaaBackup.restore(data, bytes, 'a different passphrase'),
        throwsA(isA<KontaaBackupException>()),
      );
      expect((await db.query('school')).single['name'], 'Original School');
    });

    test('refuses to restore over a different configured school', () async {
      final bytes = await KontaaBackup.create(data, 'a strong passphrase');
      final db = await data.db.database;
      await db.update(
        'school',
        {'name': 'Different School', 'code': 'SCH-2'},
        where: 'id = ?',
        whereArgs: ['school-1'],
      );

      await expectLater(
        KontaaBackup.restore(data, bytes, 'a strong passphrase'),
        throwsA(isA<KontaaBackupException>()),
      );
      expect((await db.query('school')).single['name'], 'Different School');
    });

    test('rejects a too-short passphrase', () async {
      await expectLater(
        KontaaBackup.create(data, 'short'),
        throwsA(isA<KontaaBackupException>()),
      );
    });
  });
}
