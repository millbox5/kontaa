import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/models/sync.dart';
import '../local_database.dart';

/// Synchronisation state that is not itself a domain record: conflicts waiting
/// for a decision, and the small key/value bookkeeping kept between runs.
class SyncDao {
  SyncDao(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final LocalDatabase db;
  final Uuid _uuid;

  static const String lastSuccessKey = 'sync.last_success_at';
  static const String lastAttemptKey = 'sync.last_attempt_at';
  static const String serverVersionKey = 'sync.server_version';

  Future<Database> get _handle => db.database;

  // -------------------------------------------------------------- conflicts

  Future<void> recordConflict(SyncConflict conflict) async {
    final handle = await _handle;
    await handle.insert('sync_conflicts', {
      'id': _uuid.v4(),
      'entity': conflict.entity,
      'entity_id': conflict.entityId,
      'local_updated_at': conflict.localUpdatedAt.toUtc().toIso8601String(),
      'remote_updated_at': conflict.remoteUpdatedAt.toUtc().toIso8601String(),
      'local_payload': _encode(conflict.localPayload),
      'remote_payload': _encode(conflict.remotePayload),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<SyncConflict>> openConflicts() async {
    final handle = await _handle;
    final rows = await handle.query(
      'sync_conflicts',
      where: 'resolved_at IS NULL',
      orderBy: 'remote_updated_at DESC',
    );
    return rows.map(_conflictFromRow).toList();
  }

  Future<int> openConflictCount() async {
    final handle = await _handle;
    final rows = await handle.rawQuery(
      'SELECT COUNT(*) AS total FROM sync_conflicts WHERE resolved_at IS NULL',
    );
    return (rows.single['total'] as num?)?.toInt() ?? 0;
  }

  /// Marks a conflict decided. [resolution] is `local`, `remote` or `merged`.
  Future<void> resolveConflict(
    String entity,
    String entityId,
    String resolution,
  ) async {
    final handle = await _handle;
    await handle.update(
      'sync_conflicts',
      {
        'resolved_at': DateTime.now().toUtc().toIso8601String(),
        'resolution': resolution,
      },
      where: 'entity = ? AND entity_id = ? AND resolved_at IS NULL',
      whereArgs: [entity, entityId],
    );
  }

  Future<void> clearResolvedConflicts() async {
    final handle = await _handle;
    await handle.delete('sync_conflicts', where: 'resolved_at IS NOT NULL');
  }

  // ------------------------------------------------------------- bookkeeping

  Future<String?> meta(String key) async {
    final handle = await _handle;
    final rows = await handle.query(
      'sync_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String?;
  }

  Future<void> putMeta(String key, String value) async {
    final handle = await _handle;
    await handle.insert('sync_meta', {
      'key': key,
      'value': value,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<DateTime?> lastSuccessAt() async {
    final value = await meta(lastSuccessKey);
    return value == null ? null : DateTime.tryParse(value);
  }

  Future<DateTime?> lastAttemptAt() async {
    final value = await meta(lastAttemptKey);
    return value == null ? null : DateTime.tryParse(value);
  }

  Future<String?> serverVersion() => meta(serverVersionKey);

  Future<void> recordRun({
    required DateTime attemptedAt,
    DateTime? succeededAt,
    String? serverVersion,
  }) async {
    await putMeta(lastAttemptKey, attemptedAt.toUtc().toIso8601String());
    if (succeededAt != null) {
      await putMeta(lastSuccessKey, succeededAt.toUtc().toIso8601String());
    }
    if (serverVersion != null && serverVersion.isNotEmpty) {
      await putMeta(serverVersionKey, serverVersion);
    }
  }

  /// Opaque cursor returned by the server, so the next pull can ask for
  /// changes after the last record it saw.
  Future<String?> lastPullCursor() async => meta('sync.pull_cursor');

  Future<void> setPullCursor(String cursor) =>
      putMeta('sync.pull_cursor', cursor);

  /// Drops the cursor so the next pull starts from the beginning. Used when
  /// the account/role tenant changes and the local mirror must be rebuilt.
  Future<void> clearPullCursor() async {
    final handle = await _handle;
    await handle.delete(
      'sync_meta',
      where: 'key = ?',
      whereArgs: ['sync.pull_cursor'],
    );
  }

  /// Removes accounts that were pulled from the shared cloud but carry no
  /// device password. They belong to another school; the scoped pull will
  /// bring back the current school's accounts, password hashes intact.
  ///
  /// [keepEmail] is the signed-in account and is never removed, so an admin
  /// cannot lock themselves out during the migration.
  Future<int> prunePulledUsers({required String keepEmail}) async {
    final handle = await _handle;
    final email = keepEmail.trim().toLowerCase();
    if (email.isEmpty) return 0;
    return handle.delete(
      'users',
      where:
          "(password_hash IS NULL OR password_hash = '') "
          'AND lower(username) != ? AND lower(email) != ?',
      whereArgs: [email, email],
    );
  }

  // ---------------------------------------------------------------- helpers

  static String _encode(Map<String, Object?> payload) => jsonEncode(payload);

  /// A malformed row degrades to an empty map instead of breaking a sync run.
  static Map<String, Object?> _decode(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } on FormatException {
      // Fall through to the empty map below.
    }
    return const {};
  }

  static SyncConflict _conflictFromRow(Map<String, Object?> row) =>
      SyncConflict(
        entity: row['entity']! as String,
        entityId: row['entity_id']! as String,
        localUpdatedAt: DateTime.parse(row['local_updated_at']! as String),
        remoteUpdatedAt: DateTime.parse(row['remote_updated_at']! as String),
        localPayload: _decode(row['local_payload']! as String),
        remotePayload: _decode(row['remote_payload']! as String),
        resolvedAt: row['resolved_at'] == null
            ? null
            : DateTime.parse(row['resolved_at']! as String),
        resolution: row['resolution'] as String?,
      );
}
