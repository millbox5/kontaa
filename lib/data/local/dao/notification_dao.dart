import 'dart:async';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../local_database.dart';
import '../../../services/notifications/windows_notifications.dart';

/// One in-app notification.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.createdAt,
    this.body = '',
    this.userId = '',
    this.permission = '',
    this.entity = '',
    this.entityId = '',
    this.readAt,
  });

  final String id;

  /// e.g. `approval_needed`, `ready_to_issue`, `request_update`.
  final String kind;
  final String title;
  final String body;

  /// Who it is for: one person, or everyone holding [permission].
  final String userId;
  final String permission;
  final String entity;
  final String entityId;
  final DateTime createdAt;
  final DateTime? readAt;

  bool get isRead => readAt != null;

  factory AppNotification.fromMap(Map<String, Object?> map) => AppNotification(
    id: map['id']! as String,
    kind: map['kind']! as String,
    title: map['title']! as String,
    body: (map['body'] as String?) ?? '',
    userId: (map['user_id'] as String?) ?? '',
    permission: (map['permission'] as String?) ?? '',
    entity: (map['entity'] as String?) ?? '',
    entityId: (map['entity_id'] as String?) ?? '',
    createdAt:
        DateTime.tryParse(map['created_at'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    readAt: DateTime.tryParse(map['read_at'] as String? ?? ''),
  );
}

/// In-app notifications.
///
/// Device-local and never synced: each machine works out its own from the
/// data it holds, so a notification id is derived from the event (for example
/// `ready:<requisition>`) and the same event never notifies twice.
class NotificationDao {
  NotificationDao(this.db, {WindowsNotifications? nativeNotifications})
    : _nativeNotifications = nativeNotifications ?? WindowsNotifications();

  final LocalDatabase db;
  final WindowsNotifications _nativeNotifications;

  /// Adds a notification unless one with the same id already exists.
  Future<bool> addOnce({
    required String id,
    required String kind,
    required String title,
    String body = '',
    String userId = '',
    String permission = '',
    String entity = '',
    String entityId = '',
  }) async {
    final handle = await db.database;
    final inserted = await handle.insert('notifications', {
      'id': id,
      'kind': kind,
      'title': title,
      'body': body,
      'user_id': userId,
      'permission': permission,
      'entity': entity,
      'entity_id': entityId,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (inserted > 0) {
      unawaited(
        _nativeNotifications.show(id: id, title: title, body: body),
      );
    }
    return inserted > 0;
  }

  /// Notifications meant for [userId] or for anyone with one of
  /// [permissions], newest first.
  Future<List<AppNotification>> forUser(
    String userId,
    Set<String> permissions, {
    int limit = 100,
  }) async {
    final handle = await db.database;
    final (clause, args) = _audience(userId, permissions);
    final rows = await handle.query(
      'notifications',
      where: clause,
      whereArgs: args,
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(AppNotification.fromMap).toList();
  }

  Future<int> unreadCount(String userId, Set<String> permissions) async {
    final handle = await db.database;
    final (clause, args) = _audience(userId, permissions);
    final rows = await handle.rawQuery(
      'SELECT COUNT(*) AS total FROM notifications '
      'WHERE read_at IS NULL AND ($clause)',
      args,
    );
    return (rows.single['total'] as num?)?.toInt() ?? 0;
  }

  Future<void> markRead(String id) async {
    final handle = await db.database;
    await handle.update(
      'notifications',
      {'read_at': DateTime.now().toUtc().toIso8601String()},
      where: 'id = ? AND read_at IS NULL',
      whereArgs: [id],
    );
  }

  Future<void> markAllRead(String userId, Set<String> permissions) async {
    final handle = await db.database;
    final (clause, args) = _audience(userId, permissions);
    await handle.update(
      'notifications',
      {'read_at': DateTime.now().toUtc().toIso8601String()},
      where: 'read_at IS NULL AND ($clause)',
      whereArgs: args,
    );
  }

  /// Marks the notifications about one record as read, e.g. once it is acted
  /// on, so the bell does not keep asking.
  Future<void> resolve(String entity, String entityId, {String? kind}) async {
    final handle = await db.database;
    await handle.update(
      'notifications',
      {'read_at': DateTime.now().toUtc().toIso8601String()},
      where:
          'entity = ? AND entity_id = ? AND read_at IS NULL'
          '${kind == null ? '' : ' AND kind = ?'}',
      whereArgs: [entity, entityId, ?kind],
    );
  }

  static (String, List<Object?>) _audience(
    String userId,
    Set<String> permissions,
  ) {
    final perms = permissions.toList();
    final placeholders = List.filled(perms.length, '?').join(', ');
    final clause = perms.isEmpty
        ? 'user_id = ?'
        : "user_id = ? OR (user_id = '' AND permission IN ($placeholders))";
    return (clause, [userId, ...perms]);
  }
}
