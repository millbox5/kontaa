import 'package:uuid/uuid.dart';

import '../../../domain/models/audit.dart';
import '../local_database.dart';

/// The audit trail.
///
/// Append-only by design: there is no update or delete method. Rows stay on the
/// device even after they have been pushed, because a school may be asked to
/// produce them during an inspection without network access.
class AuditDao {
  AuditDao(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final LocalDatabase db;
  final Uuid _uuid;

  /// Matches the sign-in attempt outcomes used by the login screen.
  static const String actionLogin = 'login';
  static const String actionLoginFailed = 'login_failed';
  static const String actionLogout = 'logout';
  static const String actionCreate = 'create';
  static const String actionUpdate = 'update';
  static const String actionDelete = 'delete';
  static const String actionApprove = 'approve';
  static const String actionReject = 'reject';
  static const String actionIssue = 'issue';
  static const String actionReceive = 'receive';
  static const String actionActivateLicence = 'activate_licence';
  static const String actionSyncRun = 'sync_run';

  /// Records an action. Never throws into the caller's flow.
  Future<void> record({
    required String action,
    required String entity,
    required String entityId,
    required String performedBy,
    String summary = '',
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    String machineId = '',
    DateTime? performedAt,
  }) async {
    final entry = AuditLog(
      id: _uuid.v4(),
      action: action,
      entity: entity,
      entityId: entityId,
      performedBy: performedBy,
      performedAt: performedAt ?? DateTime.now().toUtc(),
      summary: summary,
      before: before,
      after: after,
      machineId: machineId,
    );
    final handle = await db.database;
    await handle.insert('audit_logs', entry.toMap());
  }

  /// Compares two versions of a record and logs only the fields that changed.
  Future<void> recordChange({
    required String entity,
    required String entityId,
    required String performedBy,
    required Map<String, Object?> before,
    required Map<String, Object?> after,
    String action = actionUpdate,
    String machineId = '',
  }) async {
    final changed = _diff(before, after);
    if (changed.isEmpty && action == actionUpdate) return;

    await record(
      action: action,
      entity: entity,
      entityId: entityId,
      performedBy: performedBy,
      summary: changed.isEmpty
          ? '${entityLabel(entity)} $action'
          : '${entityLabel(entity)}: ${changed.keys.join(', ')}',
      before: changed.isEmpty
          ? null
          : {for (final k in changed.keys) k: before[k]},
      after: changed.isEmpty
          ? null
          : {for (final k in changed.keys) k: after[k]},
      machineId: machineId,
    );
  }

  Future<List<AuditLog>> list({
    String? entity,
    String? entityId,
    String? performedBy,
    String? action,
    DateTime? from,
    DateTime? to,
    String? search,
    int limit = 200,
    int offset = 0,
  }) async {
    final clauses = <String>[];
    final args = <Object?>[];

    if (entity != null) {
      clauses.add('entity = ?');
      args.add(entity);
    }
    if (entityId != null) {
      clauses.add('entity_id = ?');
      args.add(entityId);
    }
    if (performedBy != null) {
      clauses.add('performed_by = ?');
      args.add(performedBy);
    }
    if (action != null) {
      clauses.add('action = ?');
      args.add(action);
    }
    if (from != null) {
      clauses.add('performed_at >= ?');
      args.add(from.toUtc().toIso8601String());
    }
    if (to != null) {
      clauses.add('performed_at <= ?');
      args.add(to.toUtc().toIso8601String());
    }
    if (search != null && search.trim().isNotEmpty) {
      clauses.add('(summary LIKE ? OR entity LIKE ?)');
      final pattern = '%${search.trim()}%';
      args
        ..add(pattern)
        ..add(pattern);
    }

    final handle = await db.database;
    final rows = await handle.query(
      'audit_logs',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'performed_at DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map(AuditLog.fromMap).toList();
  }

  /// Audit rows joined with the actor's name for the audit screen.
  Future<List<Map<String, Object?>>> listDetailed({
    String? entity,
    String? action,
    DateTime? from,
    DateTime? to,
    int limit = 200,
    int offset = 0,
  }) {
    final clauses = <String>['1 = 1'];
    final args = <Object?>[];
    if (entity != null) {
      clauses.add('a.entity = ?');
      args.add(entity);
    }
    if (action != null) {
      clauses.add('a.action = ?');
      args.add(action);
    }
    if (from != null) {
      clauses.add('a.performed_at >= ?');
      args.add(from.toUtc().toIso8601String());
    }
    if (to != null) {
      clauses.add('a.performed_at <= ?');
      args.add(to.toUtc().toIso8601String());
    }
    args
      ..add(limit)
      ..add(offset);

    return _raw('''
      SELECT a.*, u.full_name AS user_name
      FROM audit_logs a
      LEFT JOIN users u ON u.id = a.performed_by
      WHERE ${clauses.join(' AND ')}
      ORDER BY a.performed_at DESC
      LIMIT ? OFFSET ?
      ''', args);
  }

  Future<int> count({DateTime? from, DateTime? to}) async {
    final clauses = <String>['1 = 1'];
    final args = <Object?>[];
    if (from != null) {
      clauses.add('performed_at >= ?');
      args.add(from.toUtc().toIso8601String());
    }
    if (to != null) {
      clauses.add('performed_at <= ?');
      args.add(to.toUtc().toIso8601String());
    }
    final rows = await _raw(
      'SELECT COUNT(*) AS total FROM audit_logs WHERE ${clauses.join(' AND ')}',
      args,
    );
    return (rows.single['total'] as num?)?.toInt() ?? 0;
  }

  /// Actions grouped by type, for the audit summary card.
  Future<List<Map<String, Object?>>> summaryByAction({int days = 30}) {
    final since = DateTime.now()
        .toUtc()
        .subtract(Duration(days: days))
        .toIso8601String();
    return _raw(
      '''
      SELECT action, COUNT(*) AS total
      FROM audit_logs
      WHERE performed_at >= ?
      GROUP BY action
      ORDER BY total DESC
      ''',
      [since],
    );
  }

  Future<List<Map<String, Object?>>> _raw(
    String sql, [
    List<Object?>? args,
  ]) async {
    final handle = await db.database;
    return handle.rawQuery(sql, args);
  }

  /// Fields whose string representation differs between the two versions.
  static Map<String, List<Object?>> _diff(
    Map<String, Object?> before,
    Map<String, Object?> after,
  ) {
    final result = <String, List<Object?>>{};
    for (final key in {...before.keys, ...after.keys}) {
      if (before[key]?.toString() != after[key]?.toString()) {
        result[key] = [before[key], after[key]];
      }
    }
    return result;
  }

  static String entityLabel(String entity) {
    final words = entity
        .replaceAll('_', ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return entity;
    return words
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ')
        .replaceAll(RegExp(r's$'), '');
  }
}
