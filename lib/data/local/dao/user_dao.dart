import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/enums.dart';
import '../../../domain/models/user.dart';
import 'base_dao.dart';

/// Roles and their permission bundles.
class RoleDao extends BaseDao<Role> {
  RoleDao(super.db, super.outbox) : super(table: 'roles', syncPriority: 0);

  @override
  Role fromMap(Map<String, Object?> map) => Role.fromMap(map);

  @override
  Map<String, Object?> toMap(Role entity) => entity.toMap();

  Future<Role?> findByCode(String code) => findOneBy('code', code);

  /// Roles a user may be assigned: built-in roles first, then custom ones.
  Future<List<Role>> assignable() =>
      findAll(orderBy: 'is_system DESC, name ASC');

  /// Replaces a role's permission bundle.
  ///
  /// The built-in matrix is only a default: once an administrator edits a role
  /// the stored bundle becomes authoritative.
  Future<void> setPermissions(String roleId, Set<String> permissions) async {
    final role = await findById(roleId);
    if (role == null) return;
    await save(
      role.copyWith(
        permissions: permissions,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<Set<String>> permissionsForRole(String roleId) async {
    final role = await findById(roleId);
    return role?.permissions ?? const {};
  }
}

/// User accounts.
class UserDao extends BaseDao<AppUser> {
  UserDao(super.db, super.outbox, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid(),
      super(table: 'users', syncPriority: 1);

  final Uuid _uuid;

  @override
  AppUser fromMap(Map<String, Object?> map) => AppUser.fromMap(map);

  @override
  Map<String, Object?> toMap(AppUser entity) =>
      entity.toMap(includeSecrets: true);

  /// Password material is device-local: it must never be uploaded.
  @override
  Map<String, Object?> remotePayload(AppUser entity) => entity.toRemoteJson();

  /// A pulled user row carries no password columns, so the locally stored hash
  /// is kept — otherwise syncing would silently disable every account.
  @override
  Future<void> applyRemote(
    Map<String, Object?> row, {
    DatabaseExecutor? executor,
  }) async {
    final id = row['id'];
    final exec = executor ?? await db.database;
    final existing = id == null
        ? const <Map<String, Object?>>[]
        : await exec.query(
            'users',
            columns: ['password_hash', 'password_salt', 'signature'],
            where: 'id = ?',
            whereArgs: [id],
            limit: 1,
          );
    // The base class adopts a server row onto the local row with the same
    // username. Remember that local id so references the base class cannot
    // see (JSON approver lists, device-local notifications) move too.
    final adoptedId = id is String && id.isNotEmpty
        ? await _localIdForUsername(exec, row['username'], id)
        : null;

    await super.applyRemote({
      ...row,
      if (existing.isNotEmpty) ...{
        'password_hash':
            row['password_hash'] ?? existing.single['password_hash'],
        'password_salt':
            row['password_salt'] ?? existing.single['password_salt'],
        // A signature saved here but not uploaded yet must survive a pull
        // that does not carry one.
        if ((row['signature']?.toString() ?? '').isEmpty)
          'signature': existing.single['signature'],
      },
    }, executor: executor);

    if (adoptedId != null && id is String && adoptedId != id) {
      await _mergeUserReferences(adoptedId, id, executor: executor);
    }
  }

  Future<String?> _localIdForUsername(
    DatabaseExecutor exec,
    Object? username,
    String newId,
  ) async {
    if (username is! String || username.isEmpty) return null;
    final clash = await exec.query(
      'users',
      columns: const ['id'],
      where: 'username = ? AND id <> ?',
      whereArgs: [username, newId],
      limit: 1,
    );
    return clash.isEmpty ? null : clash.single['id'] as String;
  }

  /// Moves the references the generic child list cannot express.
  ///
  /// A requisition's approver snapshot is a JSON list and notifications are
  /// device-local, so both need rewriting by hand. Queued payloads are fixed
  /// too: otherwise the next push would send the retired id and the server
  /// would no longer recognise the person.
  Future<void> _mergeUserReferences(
    String oldId,
    String newId, {
    DatabaseExecutor? executor,
  }) async {
    Future<void> work(DatabaseExecutor exec) async {
      final rows = await exec.query(
        'requisitions',
        columns: const ['id', 'approver_ids'],
        where: 'approver_ids LIKE ?',
        whereArgs: ['%$oldId%'],
      );
      for (final row in rows) {
        final decoded = _decodeIds(row['approver_ids']);
        if (decoded == null) continue;
        final moved = <String>[];
        for (final id in decoded) {
          final next = id == oldId ? newId : id;
          if (!moved.contains(next)) moved.add(next);
        }
        await exec.update(
          'requisitions',
          {'approver_ids': jsonEncode(moved)},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }

      await exec.update(
        'notifications',
        {'user_id': newId},
        where: 'user_id = ?',
        whereArgs: [oldId],
      );
      await exec.update(
        'audit_logs',
        {'performed_by': newId},
        where: 'performed_by = ?',
        whereArgs: [oldId],
      );
      await exec.rawUpdate(
        'UPDATE sync_queue SET payload = REPLACE(payload, ?, ?) '
        'WHERE payload LIKE ?',
        [oldId, newId, '%$oldId%'],
      );
    }

    if (executor != null) {
      await work(executor);
      return;
    }
    final handle = await db.database;
    await handle.transaction(work);
  }

  static List<String>? _decodeIds(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! List) return null;
      return [for (final id in decoded) id.toString()];
    } on FormatException {
      return null;
    }
  }

  Future<AppUser?> findByUsername(String username) =>
      findOneBy('username', username);

  /// The account using [email] (compared without case), if any.
  Future<AppUser?> findByEmail(String email) async {
    final address = email.trim().toLowerCase();
    if (address.isEmpty) return null;
    final rows = await findAll(
      where: 'LOWER(email) = ? OR LOWER(username) = ?',
      whereArgs: [address, address],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Stores [userId]'s signature on this computer. The owner's copy reaches
  /// the server through its own route, never through a user push, so this
  /// does not touch the outbox.
  Future<void> setSignature(String userId, String? signature) async {
    final handle = await db.database;
    await handle.update(
      'users',
      {'signature': signature},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<List<AppUser>> activeUsers() =>
      findAll(where: 'is_active = 1', orderBy: 'full_name ASC');

  Future<List<AppUser>> search(String term) {
    final pattern = '%${term.trim()}%';
    return findAll(
      where: 'full_name LIKE ? OR username LIKE ? OR email LIKE ?',
      whereArgs: [pattern, pattern, pattern],
      orderBy: 'full_name ASC',
      limit: 50,
    );
  }

  Future<List<AppUser>> byRole(String roleId) => findAll(
    where: 'role_id = ?',
    whereArgs: [roleId],
    orderBy: 'full_name ASC',
  );

  /// Number of accounts that can still sign in, used to enforce licence seats.
  Future<int> activeCount() async {
    final result = await raw(
      'SELECT COUNT(*) AS total FROM users WHERE is_active = 1 AND deleted_at IS NULL',
    );
    return (result.single['total'] as num?)?.toInt() ?? 0;
  }

  /// Every permission code granted to a user through their role.
  Future<Set<String>> permissionsFor(String userId) async {
    final result = await raw(
      '''
      SELECT r.permissions AS permissions
      FROM users u
      JOIN roles r ON r.id = u.role_id
      WHERE u.id = ? AND u.deleted_at IS NULL AND r.deleted_at IS NULL
      ''',
      [userId],
    );
    if (result.isEmpty) return const {};
    final encoded = result.single['permissions'] as String? ?? '[]';
    return Role.fromMap({'id': 'x', 'permissions': encoded}).permissions;
  }

  Future<void> setPassword(
    String userId, {
    required String passwordHash,
    required String passwordSalt,
    bool mustChange = false,
  }) async {
    final user = await findById(userId);
    if (user == null) return;
    await save(
      user.copyWith(
        passwordHash: passwordHash,
        passwordSalt: passwordSalt,
        mustChangePassword: mustChange,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<void> recordLogin(String userId) async {
    final handle = await db.database;
    // Local bookkeeping only: the login timestamp is not worth a sync round
    // trip, so the row is updated without touching the outbox.
    await handle.update(
      'users',
      {
        'last_login_at': DateTime.now().toUtc().toIso8601String(),
        'must_change_password': 0,
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  /// Stores the password hash after a successful PocketBase sign-in.
  ///
  /// This is local bookkeeping: the hash never leaves the device and must not
  /// create an outbox entry.
  Future<void> setLocalPassword(String userId, String passwordHash) async {
    final handle = await db.database;
    await handle.update(
      'users',
      {'password_hash': passwordHash, 'password_salt': ''},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  /// Keeps the "choose a new password" flag in step with PocketBase without
  /// creating a sync round trip.
  Future<void> setMustChangePassword(String userId, bool value) async {
    final handle = await db.database;
    await handle.update(
      'users',
      {'must_change_password': value ? 1 : 0},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<void> setActive(String userId, bool isActive) async {
    final user = await findById(userId);
    if (user == null) return;
    await save(
      user.copyWith(isActive: isActive, updatedAt: DateTime.now().toUtc()),
    );
  }

  /// Users other than [exceptUserId], used when the last administrator must be
  /// protected from being disabled or deleted.
  Future<int> otherActiveAdmins(
    String roleId, {
    required String exceptUserId,
  }) async {
    final result = await raw(
      '''
      SELECT COUNT(*) AS total FROM users
      WHERE role_id = ? AND is_active = 1 AND deleted_at IS NULL AND id <> ?
      ''',
      [roleId, exceptUserId],
    );
    return (result.single['total'] as num?)?.toInt() ?? 0;
  }

  /// Seeds the first administrator during onboarding.
  Future<AppUser> createUser({
    required String username,
    required String fullName,
    required String roleId,
    required String passwordHash,
    required String passwordSalt,
    String email = '',
    String phone = '',
    String department = '',
  }) async {
    final now = DateTime.now().toUtc();
    final user = AppUser(
      id: _uuid.v4(),
      username: username.trim().toLowerCase(),
      fullName: fullName,
      roleId: roleId,
      email: email,
      phone: phone,
      department: department,
      passwordHash: passwordHash,
      passwordSalt: passwordSalt,
      createdAt: now,
      updatedAt: now,
    );
    await save(user);
    return user;
  }

  /// Role code for a user, used by the login screen to seed the session.
  Future<UserRoleCode?> roleCodeFor(AppUser user) async {
    final result = await raw(
      'SELECT code FROM roles WHERE id = ? AND deleted_at IS NULL',
      [user.roleId],
    );
    if (result.isEmpty) return null;
    return UserRoleCode.tryFromStorage(result.single['code']! as String);
  }

  /// Full role row for a user, so the session can hold its permission set.
  Future<Role?> roleFor(AppUser user) async {
    final result = await raw(
      'SELECT * FROM roles WHERE id = ? AND deleted_at IS NULL',
      [user.roleId],
    );
    return result.isEmpty ? null : Role.fromMap(result.single);
  }
}
