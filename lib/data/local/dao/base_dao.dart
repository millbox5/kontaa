import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../domain/enums.dart';
import '../../../domain/models/base_entity.dart';
import '../../../domain/models/sync.dart';
import '../local_database.dart';
import '../sync_outbox.dart';
import '../sync_target.dart';

/// Shared persistence behaviour for every syncable table.
///
/// Writes always do two things in one transaction: upsert the row and queue the
/// matching change in the [SyncOutbox]. Either both land or neither does, which
/// is what makes the offline queue trustworthy.
abstract class BaseDao<T extends SyncableEntity> implements SyncTarget {
  BaseDao(
    this.db,
    this.outbox, {
    required this.table,
    this.syncPriority = 5,
  });

  final LocalDatabase db;
  final SyncOutbox outbox;

  @override
  final String table;

  /// Lower values reach the server first. Master data (categories, items,
  /// stores) is queued before transactions so the server never receives a
  /// movement referencing an item it has not seen.
  final int syncPriority;

  T fromMap(Map<String, Object?> map);
  Map<String, Object?> toMap(T entity);

  Future<Database> get handle => db.database;

  /// The columns pushed to the server. Local bookkeeping is stripped out.
  Map<String, Object?> remotePayload(T entity) {
    final payload = Map<String, Object?>.from(toMap(entity))
      ..remove('sync_state')
      ..remove('remote_id');
    return payload;
  }

  /// Inserts or updates a record and queues it for sync.
  Future<void> save(T entity, {DatabaseExecutor? executor}) async {
    final operation =
        entity.remoteId == null ? SyncOperation.create : SyncOperation.update;
    final row = {
      ...toMap(entity),
      'sync_state': SyncState.pending.storageKey,
    };

    await _inTransaction(executor, (exec) async {
      await exec.insert(
        table,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await outbox.recordChange(
        entity: table,
        entityId: entity.id,
        operation: operation,
        payload: remotePayload(entity),
        priority: syncPriority,
        executor: exec,
      );
    });
  }

  /// Inserts several records in a single transaction.
  Future<void> saveAll(Iterable<T> entities, {DatabaseExecutor? executor}) async {
    final list = entities.toList(growable: false);
    if (list.isEmpty) return;
    await _inTransaction(executor, (exec) async {
      for (final entity in list) {
        await save(entity, executor: exec);
      }
    });
  }

  /// Soft-deletes a record: the row stays so the deletion can be replicated.
  Future<void> softDelete(String id, {DatabaseExecutor? executor}) async {
    final now = DateTime.now().toUtc();
    await _inTransaction(executor, (exec) async {
      await exec.update(
        table,
        {
          'deleted_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
          'sync_state': SyncState.pending.storageKey,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await outbox.recordChange(
        entity: table,
        entityId: id,
        operation: SyncOperation.delete,
        payload: {'id': id, 'deleted_at': now.toIso8601String()},
        priority: syncPriority,
        executor: exec,
      );
    });
  }

  /// Restores a soft-deleted record and queues the reversal.
  Future<void> restore(String id) async {
    final entity = await findById(id, includeDeleted: true);
    if (entity == null) return;

    final now = DateTime.now().toUtc();
    await _inTransaction(null, (exec) async {
      await exec.update(
        table,
        {
          'deleted_at': null,
          'updated_at': now.toIso8601String(),
          'sync_state': SyncState.pending.storageKey,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await outbox.recordChange(
        entity: table,
        entityId: id,
        // A row the server never saw is still a create.
        operation:
            entity.remoteId == null ? SyncOperation.create : SyncOperation.update,
        payload: remotePayload(entity),
        priority: syncPriority,
        executor: exec,
      );
    });
  }

  Future<T?> findById(String id, {bool includeDeleted = false}) async {
    final handle = await db.database;
    final rows = await handle.query(
      table,
      where: includeDeleted ? 'id = ?' : 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : fromMap(rows.single);
  }

  Future<T?> findOneBy(
    String column,
    Object? value, {
    bool includeDeleted = false,
  }) async {
    final handle = await db.database;
    final rows = await handle.query(
      table,
      where: includeDeleted ? '$column = ?' : '$column = ? AND deleted_at IS NULL',
      whereArgs: [value],
      limit: 1,
    );
    return rows.isEmpty ? null : fromMap(rows.single);
  }

  Future<List<T>> findAll({
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
    bool includeDeleted = false,
  }) async {
    final handle = await db.database;
    final rows = await handle.query(
      table,
      where: _combineWithAlive(where, includeDeleted),
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
    );
    return rows.map(fromMap).toList();
  }

  Future<int> count({String? where, List<Object?>? whereArgs}) async {
    final handle = await db.database;
    final result = await handle.rawQuery(
      'SELECT COUNT(*) AS total FROM $table WHERE ${_combineWithAlive(where, false)}',
      whereArgs,
    );
    return (result.single['total'] as num?)?.toInt() ?? 0;
  }

  /// Raw aggregate query, used by the dashboard and reports.
  Future<List<Map<String, Object?>>> raw(
    String sql, [
    List<Object?>? args,
  ]) async {
    final handle = await db.database;
    return handle.rawQuery(sql, args);
  }

  /// Local sync position of one record, used to detect conflicts on pull.
  @override
  Future<LocalRecordState?> localState(String id) async {
    final handle = await db.database;
    final rows = await handle.query(
      table,
      columns: ['sync_state', 'updated_at', 'deleted_at'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final row = rows.single;
    return LocalRecordState(
      syncState: SyncState.fromStorage(row['sync_state'] as String? ?? ''),
      updatedAt: DateTime.tryParse(row['updated_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      isDeleted: row['deleted_at'] != null,
    );
  }

  /// Marks a record as synced once the server has accepted it.
  @override
  Future<void> markSynced(String id, {int? remoteId}) async {
    final handle = await db.database;
    await handle.update(
      table,
      {
        'sync_state': SyncState.synced.storageKey,
        'remote_id': remoteId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Overwrites the local row with the server's copy after a pull.
  ///
  /// Deliberately does *not* queue an outbox entry — the row came from the
  /// server, so echoing it back would create an infinite loop.
  @override
  Future<void> applyRemote(Map<String, Object?> row, {DatabaseExecutor? executor}) async {
    final exec = executor ?? await db.database;
    await exec.insert(
      table,
      {...row, 'sync_state': SyncState.synced.storageKey},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static String _combineWithAlive(String? where, bool includeDeleted) {
    if (includeDeleted) return where ?? '1 = 1';
    return where == null ? 'deleted_at IS NULL' : '($where) AND deleted_at IS NULL';
  }

  /// Runs [work] in the caller's transaction, or opens one if there is none.
  Future<void> _inTransaction(
    DatabaseExecutor? executor,
    Future<void> Function(DatabaseExecutor exec) work,
  ) async {
    if (executor != null) {
      await work(executor);
      return;
    }
    final handle = await db.database;
    await handle.transaction(work);
  }
}
