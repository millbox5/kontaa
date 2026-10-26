import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';
import '../rbac/permissions.dart';

/// A role is a named bundle of permissions.
///
/// The built-in roles come from [Permissions.defaultMatrix]; administrators may
/// add their own and adjust the bundles afterwards.
class Role extends SyncableEntity {
  const Role({
    required super.id,
    required this.code,
    required this.name,
    required this.permissions,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.description = '',
    this.isSystem = false,
  });

  final String code;
  final String name;
  final String description;
  final Set<String> permissions;

  /// Built-in roles cannot be deleted, only their permission bundle edited.
  final bool isSystem;

  UserRoleCode? get builtInCode => UserRoleCode.tryFromStorage(code);

  factory Role.fromMap(Map<String, Object?> map) {
    final isSystem = readBool(map, 'is_system');
    final stored = readStringList(map, 'permissions');
    final code = readString(map, 'code');
    return Role(
      id: readString(map, 'id'),
      code: code,
      name: readString(map, 'name'),
      description: readString(map, 'description'),
      // Fall back to the built-in matrix so a role row seeded without its
      // permission list still behaves correctly.
      permissions: stored.isNotEmpty
          ? stored.toSet()
          : (UserRoleCode.tryFromStorage(code) != null
                ? _defaultPermissions(code)
                : const {}),
      isSystem: isSystem,
      createdAt: readDateTime(map, 'created_at'),
      updatedAt: readDateTime(map, 'updated_at'),
      deletedAt: readDateTimeOrNull(map, 'deleted_at'),
      syncState: SyncState.fromStorage(readString(map, 'sync_state')),
      remoteId: readIntOrNull(map, 'remote_id'),
    );
  }

  static Set<String> _defaultPermissions(String code) {
    final role = UserRoleCode.tryFromStorage(code);
    if (role == null) return const {};
    return Permissions.defaultMatrix[role] ?? const {};
  }

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'code': code,
    'name': name,
    'description': description,
    'is_system': isSystem ? 1 : 0,
    'permissions': (permissions.toList()..sort()),
  };

  Role copyWith({
    String? name,
    String? description,
    Set<String>? permissions,
    bool? isSystem,
    DateTime? updatedAt,
  }) => Role(
    id: id,
    code: code,
    name: name ?? this.name,
    description: description ?? this.description,
    permissions: permissions ?? this.permissions,
    isSystem: isSystem ?? this.isSystem,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    syncState: syncState,
    remoteId: remoteId,
  );
}

/// A person who signs in to the application.
class AppUser extends SyncableEntity {
  const AppUser({
    required super.id,
    required this.username,
    required this.fullName,
    required this.roleId,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.email = '',
    this.phone = '',
    this.department = '',
    this.isActive = true,
    this.mustChangePassword = false,
    this.lastLoginAt,
    this.passwordHash,
    this.passwordSalt,
    this.jobTitle = '',
    this.signature,
  });

  final String username;

  /// Printed under the name on documents, e.g. "Workshop Assistant".
  final String jobTitle;

  /// The person's signature as a base64 PNG with a transparent background,
  /// printed on the requisition form. Null until they upload one.
  final String? signature;

  bool get hasSignature => (signature ?? '').isNotEmpty;
  final String fullName;
  final String roleId;
  final String email;
  final String phone;
  final String department;
  final bool isActive;

  /// Set when an administrator resets a password; forces a change on next login.
  final bool mustChangePassword;
  final DateTime? lastLoginAt;

  /// Only ever held transiently while checking credentials. Null in listings.
  final String? passwordHash;
  final String? passwordSalt;

  String get initials {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  factory AppUser.fromMap(Map<String, Object?> map) => AppUser(
    id: readString(map, 'id'),
    username: readString(map, 'username'),
    fullName: readString(map, 'full_name'),
    roleId: readString(map, 'role_id'),
    email: readString(map, 'email'),
    phone: readString(map, 'phone'),
    department: readString(map, 'department'),
    isActive: readBool(map, 'is_active', fallback: true),
    mustChangePassword: readBool(map, 'must_change_password'),
    lastLoginAt: readDateTimeOrNull(map, 'last_login_at'),
    passwordHash: readStringOrNull(map, 'password_hash'),
    passwordSalt: readStringOrNull(map, 'password_salt'),
    jobTitle: readString(map, 'job_title'),
    signature: readStringOrNull(map, 'signature'),
    createdAt: readDateTime(map, 'created_at'),
    updatedAt: readDateTime(map, 'updated_at'),
    deletedAt: readDateTimeOrNull(map, 'deleted_at'),
    syncState: SyncState.fromStorage(readString(map, 'sync_state')),
    remoteId: readIntOrNull(map, 'remote_id'),
  );

  Map<String, Object?> toMap({bool includeSecrets = false}) => {
    ...baseToMap(),
    'username': username,
    'full_name': fullName,
    'role_id': roleId,
    'email': email,
    'phone': phone,
    'department': department,
    'is_active': isActive ? 1 : 0,
    'must_change_password': mustChangePassword ? 1 : 0,
    'last_login_at': encodeDateTimeOrNull(lastLoginAt),
    'job_title': jobTitle,
    'signature': signature,
    if (includeSecrets) 'password_hash': passwordHash,
    if (includeSecrets) 'password_salt': passwordSalt,
  };

  /// Never include password material when sending a user to the server.
  Map<String, Object?> toRemoteJson() => toMap();

  AppUser copyWith({
    String? username,
    String? fullName,
    String? roleId,
    String? email,
    String? phone,
    String? department,
    bool? isActive,
    bool? mustChangePassword,
    DateTime? lastLoginAt,
    String? passwordHash,
    String? passwordSalt,
    String? jobTitle,
    String? signature,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) => AppUser(
    id: id,
    username: username ?? this.username,
    fullName: fullName ?? this.fullName,
    roleId: roleId ?? this.roleId,
    email: email ?? this.email,
    phone: phone ?? this.phone,
    department: department ?? this.department,
    isActive: isActive ?? this.isActive,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    lastLoginAt: lastLoginAt ?? this.lastLoginAt,
    passwordHash: passwordHash ?? this.passwordHash,
    passwordSalt: passwordSalt ?? this.passwordSalt,
    jobTitle: jobTitle ?? this.jobTitle,
    signature: signature ?? this.signature,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    syncState: syncState ?? this.syncState,
    remoteId: remoteId ?? this.remoteId,
  );
}
