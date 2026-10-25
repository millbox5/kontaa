import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/enums.dart';
import '../../domain/models/sync.dart';
import 'local_database.dart';

/// Counts per queue state, used by the sync health screen.
class SyncQueueCounts {
  const SyncQueueCounts({
    required this.pending,
    required this.syncing,
    required this.synced,
    required this.failed,
    required this.conflict,
  });

  const SyncQueueCounts.empty()
    : pending = 0,
      syncing = 0,
      synced = 0,
      failed = 0,
      conflict = 0;

  final int pending;
  final int syncing;
  final int synced;
  final int failed;
  final int conflict;

  int get total => pending + syncing + synced + failed + conflict;

  int get unsynced => pending + syncing + failed + conflict;
}

/// The write-ahead queue that carries local changes to the school server.
///
/// Every mutation goes through [recordChange], which coalesces: because the
/// queue is unique on `(entity, entity_id)`, editing the same record five times
/// offline still results in a single upload of the final state.
class SyncOutbox {
  SyncOutbox(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final LocalDatabase db;
  final Uuid _uuid;

  static const String _table = 'sync_queue';

  Future<Database> get _handle => db.database;

  /// Queues a change, replacing any earlier queued change for the same record.
  ///
  /// Pass [executor] to run inside a caller's transaction so the record write
  /// and its queue entry commit together — a crash can never leave the two out
  /// of step.
  Future<SyncQueueItem> recordChange({
    required String entity,
    required String entityId,
    required SyncOperation operation,
    required Map<String, Object?> payload,
    int priority = 5,
    DatabaseExecutor? executor,
  }) async {
    final handle = executor ?? await _handle;
    final existing = await handle.query(
      _table,
      where: 'entity = ? AND entity_id = ?',
      whereArgs: [entity, entityId],
      limit: 1,
    );

    final now = DateTime.now().toUtc();

    if (existing.isNotEmpty) {
      final current = SyncQueueItem.fromMap(existing.single);
      final merged = _coalesce(current, operation);

      if (merged == null) {
        // A record created and deleted before it ever synced: nothing to send.
        await handle.delete(_table, where: 'id = ?', whereArgs: [current.id]);
        return current;
      }

      await handle.update(
        _table,
        {
          'operation': merged.storageKey,
          'payload': _encodePayload(payload),
          'state': SyncState.pending.storageKey,
          'last_error': null,
          'next_retry_at': null,
          // A fresh edit deserves a fresh retry budget; the backoff counter is
          // about network failures, not about how often the user typed.
          'attempts': 0,
          'priority': priority,
        },
        where: 'id = ?',
        whereArgs: [current.id],
      );

      return SyncQueueItem(
        id: current.id,
        entity: entity,
        entityId: entityId,
        operation: merged,
        payload: payload,
        queuedAt: current.queuedAt,
        priority: priority,
      );
    }

    final item = SyncQueueItem(
      id: _uuid.v4(),
      entity: entity,
      entityId: entityId,
      operation: operation,
      payload: payload,
      queuedAt: now,
      priority: priority,
    );

    await handle.insert(
      _table,
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return item;
  }

  /// Decides how an existing queued operation combines with a new one.
  ///
  /// Returns null when the pair cancels out and the entry should be dropped.
  ///
  /// The rule is driven by what the server has actually seen: an entry that is
  /// still queued has *not* been delivered, so the queued operation only tells
  /// us whether the server knows about the row yet.
  static SyncOperation? _coalesce(
    SyncQueueItem current,
    SyncOperation incoming,
  ) {
    switch (current.operation) {
      case SyncOperation.create:
        // The server has never seen this row, so any edit is still a create and
        // a delete simply cancels the whole thing.
        return incoming == SyncOperation.delete ? null : SyncOperation.create;
      case SyncOperation.update:
        // The row exists remotely: the last thing that happened to it wins.
        return incoming == SyncOperation.delete
            ? SyncOperation.delete
            : SyncOperation.update;
      case SyncOperation.delete:
        // The pending delete was never delivered, so the server still holds the
        // row. Editing or reviving it is an update, not a re-create.
        return incoming == SyncOperation.delete
            ? SyncOperation.delete
            : SyncOperation.update;
    }
  }

  /// JSON keeps the outbox readable in `sqlite3` and matches the wire format
  /// the server expects, so the payload is never re-encoded on the way out.
  static String _encodePayload(Map<String, Object?> payload) =>
      jsonEncode(payload);

  /// Oldest highest-priority entries that are actually due, skipping ones
  /// already in flight, still backed off, or out of retry budget.
  Future<List<SyncQueueItem>> nextBatch({int limit = 50, DateTime? now}) async {
    final handle = await _handle;
    final dueBefore = (now ?? DateTime.now().toUtc()).toIso8601String();
    final rows = await handle.query(
      _table,
      where:
          "state IN ('pending', 'failed') "
          'AND (next_retry_at IS NULL OR next_retry_at <= ?) '
          'AND attempts < ?',
      whereArgs: [dueBefore, SyncQueueItem.maxAttempts],
      orderBy: 'priority ASC, queued_at ASC',
      limit: limit,
    );
    return rows.map(SyncQueueItem.fromMap).toList();
  }

  /// Marks entries as "being uploaded" so a second concurrent run skips them.
  Future<void> markInFlight(List<SyncQueueItem> items) async {
    if (items.isEmpty) return;
    final handle = await _handle;
    final batch = handle.batch();
    for (final item in items) {
      batch.update(
        _table,
        {'state': SyncState.syncing.storageKey},
        where: 'id = ?',
        whereArgs: [item.id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> markSynced(String id) async {
    final handle = await _handle;
    await handle.delete(_table, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markFailed(String id, String error) async {
    final handle = await _handle;
    final rows = await handle.query(
      _table,
      columns: ['attempts'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final attempts = (rows.single['attempts'] as int? ?? 0) + 1;
    final now = DateTime.now().toUtc();
    final delaySeconds =
        SyncQueueItem.backoffSeconds[(attempts - 1).clamp(
          0,
          SyncQueueItem.backoffSeconds.length - 1,
        )];

    await handle.update(
      _table,
      {
        'attempts': attempts,
        'last_attempt_at': now.toIso8601String(),
        'last_error': error,
        'state': SyncState.failed.storageKey,
        'next_retry_at': now
            .add(Duration(seconds: delaySeconds))
            .toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );

    if (attempts >= SyncQueueItem.maxAttempts) {
      AppLogger.warning('Sync item $id exhausted its retry budget: $error');
    }
  }

  /// Puts an entry back at the head of the queue with a fresh retry budget.
  ///
  /// Used when a rejection was caused by a missing parent rather than by the
  /// record itself: the child has not actually been judged yet, so its
  /// attempts must not count against it.
  Future<void> resetForRetry(String id) async {
    final handle = await _handle;
    await handle.update(
      _table,
      {
        'state': SyncState.pending.storageKey,
        'attempts': 0,
        'last_error': null,
        'next_retry_at': null,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> markConflict(String id, String reason) async {
    final handle = await _handle;
    await handle.update(
      _table,
      {
        'state': SyncState.conflict.storageKey,
        'last_attempt_at': DateTime.now().toUtc().toIso8601String(),
        'last_error': reason,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Returns anything left mid-flight to the pending pool.
  ///
  /// Called at the start of a run: an item stuck in `syncing` can only mean the
  /// previous run died (app closed, machine powered off).
  Future<int> resetInFlight() async {
    final handle = await _handle;
    return handle.update(
      _table,
      {'state': SyncState.pending.storageKey},
      where: 'state = ?',
      whereArgs: [SyncState.syncing.storageKey],
    );
  }

  Future<SyncQueueCounts> counts() async {
    final handle = await _handle;
    final rows = await handle.rawQuery(
      'SELECT state, COUNT(*) AS total FROM $_table GROUP BY state',
    );
    var pending = 0, syncing = 0, synced = 0, failed = 0, conflict = 0;
    for (final row in rows) {
      final total = (row['total'] as num?)?.toInt() ?? 0;
      switch (SyncState.fromStorage(row['state']! as String)) {
        case SyncState.pending:
          pending = total;
        case SyncState.syncing:
          syncing = total;
        case SyncState.synced:
          synced = total;
        case SyncState.failed:
          failed = total;
        case SyncState.conflict:
          conflict = total;
      }
    }
    return SyncQueueCounts(
      pending: pending,
      syncing: syncing,
      synced: synced,
      failed: failed,
      conflict: conflict,
    );
  }

  /// Most recent failures, shown in the expandable panel on Sync Health.
  Future<List<SyncQueueItem>> recentFailures({int limit = 20}) async {
    final handle = await _handle;
    final rows = await handle.query(
      _table,
      where: "state IN ('failed', 'conflict')",
      orderBy: 'last_attempt_at DESC',
      limit: limit,
    );
    return rows.map(SyncQueueItem.fromMap).toList();
  }

  /// Items whose retry budget is exhausted — these need a human.
  Future<List<SyncQueueItem>> stuckItems() async {
    final handle = await _handle;
    final rows = await handle.query(
      _table,
      where: 'state = ? AND attempts >= ?',
      whereArgs: [SyncState.failed.storageKey, SyncQueueItem.maxAttempts],
      orderBy: 'queued_at ASC',
    );
    return rows.map(SyncQueueItem.fromMap).toList();
  }

  /// Re-queues everything that has failed, clearing the backoff counters.
  Future<int> retryAllFailed() async {
    final handle = await _handle;
    return handle.update(_table, {
      'state': SyncState.pending.storageKey,
      'attempts': 0,
      'last_error': null,
      'next_retry_at': null,
    }, where: "state IN ('failed', 'conflict')");
  }

  /// The queue state for one record, or null when it has nothing pending.
  ///
  /// The pull phase uses this to spot a record the user edited here while a
  /// newer version was waiting on the server.
  Future<SyncQueueItem?> forRecord(String entity, String entityId) async {
    final handle = await _handle;
    final rows = await handle.query(
      _table,
      where: 'entity = ? AND entity_id = ?',
      whereArgs: [entity, entityId],
      limit: 1,
    );
    return rows.isEmpty ? null : SyncQueueItem.fromMap(rows.single);
  }

  /// Drops queue entries for one record, used when discarding a conflict.
  Future<void> discardFor(String entity, String entityId) async {
    final handle = await _handle;
    await handle.delete(
      _table,
      where: 'entity = ? AND entity_id = ?',
      whereArgs: [entity, entityId],
    );
  }

  Future<void> clear() async {
    final handle = await _handle;
    await handle.delete(_table);
  }
}
