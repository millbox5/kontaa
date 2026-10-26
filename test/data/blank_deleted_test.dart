import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/local_schema.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('a synced row with a blank deleted marker stays visible', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);
    await data.departments.applyRemote({
      'id': 'dep1',
      'code': 'DEP-001',
      'name': 'Science',
      'approvals_required': 0,
      'max_approvers': 5,
      'is_active': 1,
      'created_at': '2026-10-26 05:28:29.694Z',
      'updated_at': '2026-10-26 05:28:29.694Z',
      'deleted_at': '',
    });
    expect((await data.departments.active()).map((d) => d.name), ['Science']);
    expect(await data.departments.overview(), hasLength(1));
  });

  test('the v6 upgrade brings back rows hidden by a blank marker', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);
    final db = await data.db.database;
    await db.insert('departments', {
      'id': 'dep1',
      'code': 'DEP-001',
      'name': 'Science',
      'created_at': '2026-10-26T05:28:29Z',
      'updated_at': '2026-10-26T05:28:29Z',
      'deleted_at': '',
      'sync_state': 'synced',
    });
    expect(await data.departments.active(), isEmpty);
    for (final statement in LocalSchema.migrations[6]!) {
      await db.execute(statement);
    }
    expect((await data.departments.active()).single.name, 'Science');
  });

  test('a copy of a real database upgrades and shows its rows', () async {
    final source = Platform.environment['KONTAA_DB_COPY'];
    if (source == null || !File(source).existsSync()) return;
    final data = AppData(LocalDatabase.atPath(source));
    await data.db.open();
    addTearDown(data.close);
    final departments = await data.departments.overview();
    final requisitions = await data.requisitions.board();
    // ignore: avoid_print
    print(
      'departments: ${departments.map((d) => d['name']).toList()}, '
      'requisitions visible: ${requisitions.length}',
    );
    expect(departments, isNotEmpty);
  });
}
