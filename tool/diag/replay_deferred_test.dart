// Replays the pulled rows a device is holding back, against a copy of its
// database, and prints why each one fails. Diagnostic only.
//   DIAG_DB=/path/copy.db flutter test tool/diag/replay_deferred_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/sync_target.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('replay', () async {
    final data = AppData(
      LocalDatabase.atPath(Platform.environment['DIAG_DB']!),
    );
    await data.db.open();
    final raw = await data.sync.meta('sync.deferred_pull') ?? '[]';
    final targets = SyncTargetRegistry.fromDaos(
      categories: data.categories,
      stores: data.stores,
      items: data.items,
      suppliers: data.suppliers,
      movements: data.movements,
      requisitions: data.requisitions,
      stockTakes: data.stockTakes,
      roles: data.roles,
      users: data.users,
      departments: data.departments,
    );
    for (final entry in jsonDecode(raw) as List) {
      final entity = entry['entity'] as String;
      final row = (entry['row'] as Map).cast<String, Object?>();
      try {
        await targets[entity]!.applyRemote(row);
        print('OK   $entity ${row['id']}');
      } catch (e) {
        print('FAIL $entity ${row['id']}: $e');
        print('     row: ${jsonEncode(row)}');
      }
    }
    await data.db.close();
  });
}
