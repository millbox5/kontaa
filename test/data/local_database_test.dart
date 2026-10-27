import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/local_schema.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/sync.dart';
import 'package:kontaa/domain/rbac/permissions.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDatabase db;

  setUp(() async {
    db = LocalDatabase.inMemory();
    await db.open();
  });

  tearDown(() async {
    await db.close();
  });

  test('migrates to the declared schema version', () async {
    final handle = await db.database;
    final version = await handle.rawQuery('PRAGMA user_version');
    expect(version.single.values.first, LocalDatabase.schemaVersion);
    expect(LocalSchema.migrations.keys, contains(LocalDatabase.schemaVersion));
  });

  test('creates every expected table', () async {
    final handle = await db.database;
    final rows = await handle.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    final tables = rows.map((r) => r['name']).toSet();

    expect(
      tables,
      containsAll(<String>[
        'school',
        'onboarding_progress',
        'install',
        'app_settings',
        'roles',
        'users',
        'audit_logs',
        'categories',
        'stores',
        'items',
        'suppliers',
        'stock_movements',
        'requisitions',
        'requisition_lines',
        'stock_takes',
        'stock_take_lines',
        'licences',
        'sync_queue',
        'sync_conflicts',
        'sync_meta',
      ]),
    );
  });

  test(
    'seeds one row per built-in role with its default permissions',
    () async {
      final handle = await db.database;
      final rows = await handle.query('roles');
      expect(rows, hasLength(UserRoleCode.values.length));

      final storekeeper = rows.firstWhere((r) => r['code'] == 'storekeeper');
      final role = Role.fromMap(storekeeper);

      expect(role.isSystem, isTrue);
      expect(role.builtInCode, UserRoleCode.storekeeper);
      expect(
        role.permissions,
        Permissions.defaultMatrix[UserRoleCode.storekeeper],
      );
      // A storekeeper must not be able to manage users or approve requisitions.
      expect(role.permissions, isNot(contains('users.manage')));
      expect(role.permissions, isNot(contains('requisitions.approve')));
    },
  );

  test('seeds the single onboarding progress row', () async {
    final handle = await db.database;
    final rows = await handle.query('onboarding_progress');
    expect(rows, hasLength(1));

    final progress = OnboardingProgress.fromMap(rows.single);
    expect(progress.completedSteps, isEmpty);
    expect(progress.currentStep, 0);
    expect(OnboardingSteps.ordered, hasLength(8));
  });

  test('enforces unique usernames', () async {
    final handle = await db.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final row = {
      'id': 'u1',
      'username': 'director',
      'full_name': 'A. Director',
      'role_id': 'role_school_admin',
      'created_at': now,
      'updated_at': now,
    };
    await handle.insert('users', row);

    expect(
      () => handle.insert('users', {...row, 'id': 'u2'}),
      throwsA(isA<Exception>()),
    );
  });

  test('rejects a user whose role does not exist', () async {
    final handle = await db.database;
    final now = DateTime.now().toUtc().toIso8601String();
    expect(
      () => handle.insert('users', {
        'id': 'u9',
        'username': 'ghost',
        'full_name': 'Ghost',
        'role_id': 'role_does_not_exist',
        'created_at': now,
        'updated_at': now,
      }),
      throwsA(isA<Exception>()),
    );
  });

  test('round-trips a school record', () async {
    final handle = await db.database;
    final school = School(
      id: 'school_1',
      name: 'GS Kigali',
      code: 'RW-001',
      type: SchoolType.secondary,
      district: 'Gasabo',
      sector: 'Remera',
      cell: 'Nyabisindu',
      village: 'Amahoro',
      phone: '0788000000',
      email: 'info@gs.rw',
      headTeacherName: 'J. Mutabazi',
      academicYear: '2026',
      currency: 'RWF',
      isConfigured: true,
      createdAt: DateTime.utc(2026, 1, 5),
      updatedAt: DateTime.utc(2026, 1, 5),
    );

    await handle.insert('school', school.toMap());
    final reloaded = School.fromMap((await handle.query('school')).single);

    expect(reloaded.name, 'GS Kigali');
    expect(reloaded.type, SchoolType.secondary);
    expect(reloaded.isConfigured, isTrue);
    expect(reloaded.fullLocation, 'Amahoro, Nyabisindu, Remera, Gasabo');
  });

  test('round-trips a sync queue item including its JSON payload', () async {
    final handle = await db.database;
    final item = SyncQueueItem(
      id: 'q1',
      entity: 'stock_movements',
      entityId: 'm1',
      operation: SyncOperation.create,
      payload: {'item_id': 'i1', 'quantity': 12, 'note': 'delivery'},
      queuedAt: DateTime.utc(2026, 2, 1, 8, 30),
      priority: 1,
    );

    await handle.insert('sync_queue', item.toMap());
    final reloaded = SyncQueueItem.fromMap(
      (await handle.query('sync_queue')).single,
    );

    expect(reloaded.entity, 'stock_movements');
    expect(reloaded.operation, SyncOperation.create);
    expect(reloaded.payload['quantity'], 12);
    expect(reloaded.isExhausted, isFalse);
    expect(reloaded.nextRetryDelay, const Duration(seconds: 1));
  });

  test('keeps at most one queue entry per record so edits coalesce', () async {
    final handle = await db.database;
    final item = SyncQueueItem(
      id: 'q1',
      entity: 'items',
      entityId: 'i1',
      operation: SyncOperation.create,
      payload: const {'name': 'Chalk'},
      queuedAt: DateTime.utc(2026, 2, 1),
    );
    await handle.insert('sync_queue', item.toMap());

    final second = SyncQueueItem(
      id: 'q2',
      entity: 'items',
      entityId: 'i1',
      operation: SyncOperation.update,
      payload: const {'name': 'Chalk (white)'},
      queuedAt: DateTime.utc(2026, 2, 2),
    );
    expect(
      () => handle.insert('sync_queue', second.toMap()),
      throwsA(isA<Exception>()),
    );
  });

  test('reset clears data but restores seeded roles', () async {
    final handle = await db.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await handle.insert('categories', {
      'id': 'c1',
      'code': 'STA',
      'name': 'Stationery',
      'created_at': now,
      'updated_at': now,
    });

    await db.reset();

    expect(await handle.query('categories'), isEmpty);
    expect(await handle.query('roles'), hasLength(UserRoleCode.values.length));
  });

  test('v8 drops approver copies stored under the truncated id', () async {
    final directory = await Directory.systemTemp.createTemp('kontaa_v7_');
    addTearDown(() => directory.delete(recursive: true));
    final path = p.join(directory.path, 'rssms.db');
    const departmentId = '47b2a611-01ca-4c32-9384-ffc51b87a45a';
    const userId = '64208e64-eea9-4fb3-91e5-56ba88e7510a';
    final canonical = DepartmentApprover.idFor(departmentId, userId);

    // A database as an older build left it.
    final old = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 7,
        onCreate: (handle, version) async {
          for (var step = 1; step <= version; step++) {
            for (final statement in LocalSchema.migrations[step]!) {
              await handle.execute(statement);
            }
          }
        },
      ),
    );
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await old.insert('departments', {
      'id': departmentId,
      'code': 'DEP-001',
      'name': 'Science',
      'created_at': now,
      'updated_at': now,
    });
    for (final id in [canonical, canonical.substring(0, 64)]) {
      await old.insert('department_approvers', {
        'id': id,
        'department_id': departmentId,
        'user_id': userId,
        'created_at': now,
        'updated_at': now,
      });
    }
    await old.close();

    final upgraded = LocalDatabase.atPath(path);
    addTearDown(upgraded.close);
    final handle = await upgraded.database;

    final rows = await handle.query('department_approvers', columns: ['id']);
    expect(rows.map((row) => row['id']), [canonical]);
  });
}
