import 'dart:convert';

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
  BaseDao(this.db, this.outbox, {required this.table, this.syncPriority = 5});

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
  int priorityFor(T entity) => syncPriority;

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
    final operation = entity.remoteId == null
        ? SyncOperation.create
        : SyncOperation.update;
    final row = {...toMap(entity), 'sync_state': SyncState.pending.storageKey};

    await _inTransaction(executor, (exec) async {
      // Update in place when the row exists. INSERT OR REPLACE would delete
      // it first, and with foreign keys on that cascades: re-saving a
      // requisition wiped its approvals, a stock take its counted lines.
      final changed = await exec.update(
        table,
        row,
        where: 'id = ?',
        whereArgs: [entity.id],
      );
      if (changed == 0) {
        await exec.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await outbox.recordChange(
        entity: table,
        entityId: entity.id,
        operation: operation,
        payload: remotePayload(entity),
        priority: priorityFor(entity),
        executor: exec,
      );
    });
  }

  /// Inserts several records in a single transaction.
  Future<void> saveAll(
    Iterable<T> entities, {
    DatabaseExecutor? executor,
  }) async {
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

  /// Writes columns on this device only, without queuing anything.
  ///
  /// Used for values every device works out for itself from synced data (a
  /// requisition's status follows from its approvals). Pushing them would let
  /// a device with stale data overwrite the server's answer. `updated_at` is
  /// left alone so the server's next copy still wins on pull.
  Future<void> writeLocalOnly(
    String id,
    Map<String, Object?> values, {
    DatabaseExecutor? executor,
  }) async {
    if (values.isEmpty) return;
    final exec = executor ?? await db.database;
    await exec.update(table, values, where: 'id = ?', whereArgs: [id]);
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
        operation: entity.remoteId == null
            ? SyncOperation.create
            : SyncOperation.update,
        payload: remotePayload(entity),
        priority: priorityFor(entity),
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
      where: includeDeleted
          ? '$column = ?'
          : '$column = ? AND deleted_at IS NULL',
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
      updatedAt:
          DateTime.tryParse(row['updated_at'] as String? ?? '') ??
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
      {'sync_state': SyncState.synced.storageKey, 'remote_id': remoteId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Re-queues a stored record without changing it.
  ///
  /// [save] cannot be used for this: it would stamp a fresh `updated_at` and
  /// discard the server's last-known copy. [recordChange] also clears an
  /// exhausted retry budget, which is what revives a record whose dependents
  /// kept failing because the server had never seen it.
  @override
  Future<List<String>> syncedIds() async {
    final handle = await db.database;
    final rows = await handle.query(
      table,
      columns: const ['id'],
      where: 'sync_state = ? AND deleted_at IS NULL',
      whereArgs: [SyncState.synced.storageKey],
    );
    return [for (final row in rows) row['id'] as String];
  }

  @override
  Future<bool> enqueueForSync(String id) async {
    final entity = await findById(id);
    if (entity == null) return false;
    await outbox.recordChange(
      entity: table,
      entityId: id,
      operation: entity.remoteId == null
          ? SyncOperation.create
          : SyncOperation.update,
      payload: remotePayload(entity),
      priority: priorityFor(entity),
    );
    return true;
  }

  /// Overwrites the local row with the server's copy after a pull.
  ///
  /// Deliberately does *not* queue an outbox entry — the row came from the
  /// server, so echoing it back would create an infinite loop.
  ///
  /// A plain `INSERT OR REPLACE` would be wrong here: the server's row can
  /// collide with a different local id on a unique column such as `code`, and
  /// REPLACE would delete the local row — cascading into `FOREIGN KEY
  /// constraint failed` whenever a child (an item, a movement) still points at
  /// it. Instead:
  ///
  ///  * same id → update in place;
  ///  * same unique key, different id → adopt the server id, repointing child
  ///    references first inside a deferred-FK transaction;
  ///  * otherwise → insert.
  @override
  Future<void> applyRemote(
    Map<String, Object?> row, {
    DatabaseExecutor? executor,
  }) async {
    final exec = executor ?? await db.database;
    // A newer server may send fields this build has no column for. Writing
    // them would fail the whole row, so keep only the columns we have.
    final columns = await _columnsOf(exec);
    final foreignKeys = await _foreignKeysOf(exec);
    final payload = <String, Object?>{
      for (final entry in row.entries)
        if (columns.isEmpty || columns.contains(entry.key))
          entry.key: _toColumn(
            entry.key,
            _blankTimestampAsNull(entry.key, entry.value),
            foreignKeys,
          ),
      'sync_state':
          (row['sync_state'] as String?) ?? SyncState.synced.storageKey,
    };
    final id = payload['id'];

    if (id is String && id.isNotEmpty) {
      final existing = await exec.query(
        table,
        columns: const ['id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await exec.update(table, payload, where: 'id = ?', whereArgs: [id]);
        return;
      }

      final conflictColumn = _conflictColumns[table];
      if (conflictColumn != null) {
        final value = payload[conflictColumn];
        if (value is String && value.isNotEmpty) {
          final clash = await exec.query(
            table,
            columns: const ['id'],
            where: '$conflictColumn = ? AND id <> ?',
            whereArgs: [value, id],
            limit: 1,
          );
          if (clash.isNotEmpty) {
            final oldId = clash.single['id'] as String;
            await _adoptRemoteRow(exec, payload, oldId: oldId, newId: id);
            // The server's copy won, so the queued push under the old local id
            // would re-send a row that no longer exists.
            await outbox.discardFor(table, oldId);
            return;
          }
        }
      }
    }

    try {
      await exec.insert(
        table,
        payload,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } on DatabaseException catch (_) {
      // A unique conflict on a column this build does not model (or a race
      // with a concurrent write): last resort, fall back to a plain replace
      // rather than failing the whole sync run.
      await exec.insert(
        table,
        payload,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Set<String>? _columns;

  /// The server sends an empty string for a timestamp that is not set.
  /// Stored as-is it reads as "set": a blank `deleted_at` hides the row from
  /// every list, since they all filter on `deleted_at IS NULL`.
  static Object? _blankTimestampAsNull(String column, Object? value) {
    if (value is String &&
        value.trim().isEmpty &&
        column.endsWith('_at') &&
        column != 'created_at' &&
        column != 'updated_at') {
      return null;
    }
    return value;
  }

  /// Brings a JSON value to what SQLite stores for it.
  ///
  /// The server sends `true`/`false`, lists (a role's permissions) and `""` for
  /// an unset relation. SQLite rejects the first two outright, and treats `""`
  /// in a foreign-key column as a link to a row that does not exist — each of
  /// which used to hold the whole row back for ever.
  static Object? _toColumn(
    String column,
    Object? value,
    Set<String> foreignKeys,
  ) {
    if (value is bool) return value ? 1 : 0;
    if (value is List || value is Map) return jsonEncode(value);
    if (value is String && value.isEmpty && foreignKeys.contains(column)) {
      return null;
    }
    return value;
  }

  Set<String>? _foreignKeys;

  Future<Set<String>> _foreignKeysOf(DatabaseExecutor exec) async {
    final cached = _foreignKeys;
    if (cached != null) return cached;
    try {
      final info = await exec.rawQuery('PRAGMA foreign_key_list($table)');
      return _foreignKeys = {for (final row in info) row['from'].toString()};
    } on Object {
      return const {};
    }
  }

  Future<Set<String>> _columnsOf(DatabaseExecutor exec) async {
    final cached = _columns;
    if (cached != null) return cached;
    try {
      final info = await exec.rawQuery('PRAGMA table_info($table)');
      return _columns = {for (final row in info) row['name'].toString()};
    } on Object {
      return const {};
    }
  }

  /// Swaps a local row onto the server's id without ever orphaning children.
  ///
  /// Child foreign keys are repointed first and the parent id last, inside one
  /// transaction with deferred constraints, so no intermediate state violates
  /// a foreign key.
  Future<void> _adoptRemoteRow(
    DatabaseExecutor exec,
    Map<String, Object?> payload, {
    required String oldId,
    required String newId,
  }) async {
    Future<void> work(DatabaseExecutor e) async {
      await e.execute('PRAGMA defer_foreign_keys = ON');
      for (final (childTable, column)
          in _childReferences[table] ?? const <(String, String)>[]) {
        await e.update(
          childTable,
          {column: newId},
          where: '$column = ?',
          whereArgs: [oldId],
        );
      }
      await e.update(table, payload, where: 'id = ?', whereArgs: [oldId]);
    }

    if (exec is Database) {
      await exec.transaction(work);
    } else {
      await work(exec);
    }
  }

  /// Unique column (other than the id) used to detect "same record, other id".
  static const Map<String, String> _conflictColumns = {
    'categories': 'code',
    'items': 'code',
    'stores': 'code',
    'suppliers': 'code',
    'roles': 'code',
    'requisitions': 'code',
    'stock_takes': 'code',
    'users': 'username',
    'departments': 'code',
  };

  /// Child tables whose foreign keys point back at the parent, so a parent id
  /// change can be repointed instead of orphaning them.
  static const Map<String, List<(String, String)>> _childReferences = {
    'roles': [('users', 'role_id')],
    'categories': [('items', 'category_id')],
    'items': [
      ('stock_movements', 'item_id'),
      ('requisition_lines', 'item_id'),
      ('stock_take_lines', 'item_id'),
    ],
    'stores': [
      ('stock_movements', 'store_id'),
      ('stock_movements', 'destination_store_id'),
      ('stock_takes', 'store_id'),
    ],
    'suppliers': [('items', 'supplier_id'), ('stock_movements', 'supplier_id')],
    'requisitions': [
      ('requisition_lines', 'requisition_id'),
      ('requisition_approvals', 'requisition_id'),
      ('stock_movements', 'requisition_id'),
    ],
    'departments': [
      ('items', 'department_id'),
      ('requisitions', 'department_id'),
      ('department_approvers', 'department_id'),
    ],
    'stock_takes': [('stock_take_lines', 'stock_take_id')],
    // A user id is copied into transactions as a snapshot ("who raised it",
    // "who approved it"). When the server hands an account a different id,
    // every one of those references has to move with it or the person stops
    // being recognised as the approver they are.
    'users': [
      ('department_approvers', 'user_id'),
      ('department_approvers', 'assigned_by'),
      ('requisitions', 'requested_by'),
      ('requisitions', 'approved_by'),
      ('requisitions', 'fulfilled_by'),
      ('requisitions', 'override_by'),
      ('requisition_approvals', 'approver_id'),
      ('stock_movements', 'created_by'),
      ('stock_movements', 'approved_by'),
      ('stock_takes', 'created_by'),
      ('stock_takes', 'completed_by'),
    ],
  };

  static String _combineWithAlive(String? where, bool includeDeleted) {
    if (includeDeleted) return where ?? '1 = 1';
    return where == null
        ? 'deleted_at IS NULL'
        : '($where) AND deleted_at IS NULL';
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
