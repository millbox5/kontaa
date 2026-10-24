import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/security/password_hasher.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/dao/school_dao.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/services/auth/auth_service.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';

/// Bridges the PocketBase account and the local one.
///
/// A user signs in once against PocketBase, the account is written into the
/// local database, and the session is cached so the next launch can sign the
/// same person in with no network at all. The cached bearer token is what the
/// sync engine presents to PocketBase.
class CloudAccountRepository {
  CloudAccountRepository({
    required this.data,
    required this.dio,
    required this.auth,
  });

  final AppData data;
  final DioClient dio;
  final CloudAuthService auth;

  /// The base URL the DioClient uses; exposed so callers can derive auth-only
  /// endpoint URLs from the same configured base.
  String get baseUrl => dio.baseUrl;

  Future<InstallIdentity> identity() => data.school.installIdentity();

  /// Whether this email already belongs to a cloud account.
  ///
  /// Purely advisory: `unknown` means the server could not be asked, and the
  /// caller must then say nothing.
  Future<AccountExistence> probeExistingAccount(String email) =>
      auth.probeExistingAccount(email);

  /// Signs in against PocketBase and adopts the account locally.
  Future<AuthResult> signIn({
    required String email,
    required String password,
  }) async {
    final install = await identity();
    try {
      final account = await auth.signIn(
        email: email,
        password: password,
        installId: install.installId,
      );
      final result = await _adopt(account, password: password);
      return result;
    } on Object catch (error) {
      final message = _friendlyAuthError(error);
      return AuthResult.failure(message);
    }
  }

  /// Creates a new school and its first administrator in PocketBase, then
  /// adopts the new account locally.
  Future<AuthResult> signUp({
    required String schoolName,
    required String fullName,
    required String email,
    required String password,
  }) async {
    final install = await identity();
    final clientId = data.newId();
    try {
      final account = await auth.signUp(
        schoolName: schoolName,
        fullName: fullName,
        email: email,
        password: password,
        installId: install.installId,
        clientId: clientId,
      );
      final result = await _adopt(account, password: password);
      return result;
    } on Object catch (error) {
      return AuthResult.failure(_friendlyAuthError(error));
    }
  }

  /// The account that signed in on this installation before, if any.
  ///
  /// This is what makes "sign in once, work offline forever" true: the local
  /// row and its role are enough to open the app with no server in sight.
  Future<AuthResult?> restore() async {
    final email = await data.school.setting(AuthStorageKeys.email);
    if (email == null || email.trim().isEmpty) return null;

    final user =
        await data.users.findByUsername(email.trim().toLowerCase()) ??
        await data.users.findOneBy('email', email.trim().toLowerCase());
    if (user == null || !user.isActive) return null;

    final role = await data.users.roleFor(user);
    if (role == null) return null;

    return AuthResult.success(user, role);
  }

  /// Refreshes the cached PocketBase token without blocking boot.
  ///
  /// Returns true when the token is still usable. A network failure is treated
  /// as "keep working offline" rather than a sign-out.
  Future<bool> refreshSession() async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.trim().isEmpty) return false;
    try {
      final refreshed = await auth.refresh(token);
      if (refreshed == null) return false;
      if (refreshed != token) {
        await data.school.putSetting(AuthStorageKeys.token, refreshed);
      }
      return true;
    } on Object {
      return true;
    }
  }

  /// Confirms that the currently cached cloud identity still matches the
  /// server's view. Failure (including being offline) is treated as "still
  /// fine"; the local row is the authority for offline sign-in.
  Future<bool> verifyCurrentlySignedIn() async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.trim().isEmpty) return true;
    return refreshSession();
  }

  /// Clears the cached cloud account. Works offline; PocketBase tokens are
  /// stateless, so there is no server-side session to revoke.
  Future<void> signOut() async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token != null && token.isNotEmpty) {
      await auth.signOut(token);
    }
    await data.school.removeSetting(AuthStorageKeys.token);
    await data.school.removeSetting(AuthStorageKeys.email);
    await data.school.removeSetting(AuthStorageKeys.userId);
    await data.school.removeSetting(AuthStorageKeys.schoolId);
  }

  /// Whether this installation currently has a PocketBase bearer token.
  Future<bool> hasCloudSession() async {
    final token = await data.school.setting(AuthStorageKeys.token);
    return token != null && token.trim().isNotEmpty;
  }

  /// Creates a staff account in PocketBase and mirrors it locally.
  ///
  /// Requires a signed-in school account. Returns a human-readable error when
  /// the caller is offline or lacks the `users.manage` permission.
  Future<String?> createStaff({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String roleCode,
  }) async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.isEmpty) {
      return 'Sign in with the school account before adding staff.';
    }

    final role =
        await data.roles.findByCode(roleCode) ??
        await data.roles.findByCode(UserRoleCode.viewer.storageKey);
    if (role == null) return 'This installation has no roles.';

    try {
      final record = await dio.postJson(
        '/api/collections/users/records',
        {
          'email': email.trim().toLowerCase(),
          'password': password,
          'passwordConfirm': password,
          'username': username.trim().toLowerCase(),
          'full_name': fullName.trim(),
          'name': fullName.trim(),
          'role': roleCode,
          'status': 'active',
          'is_active': true,
          'must_change_password': false,
          'permissions': role.permissions.toList()..sort(),
          'permission_version': 1,
        },
        headers: {'Authorization': 'Bearer $token'},
      );

      final remoteId = record['id']?.toString() ?? '';
      final clientId = record['client_id']?.toString() ?? '';
      final localId = clientId.isNotEmpty
          ? clientId
          : (remoteId.isNotEmpty ? remoteId : data.newId());
      final now = DateTime.now().toUtc();

      await data.users.applyRemote({
        'id': localId,
        'username': username.trim().toLowerCase(),
        'full_name': fullName.trim(),
        'role_id': role.id,
        'email': email.trim().toLowerCase(),
        'phone': '',
        'department': '',
        'is_active': 1,
        'must_change_password': 0,
        'last_login_at': null,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'sync_state': SyncState.synced.storageKey,
      });
      await data.users.setLocalPassword(localId, PasswordHasher.hash(password));

      // Link the PocketBase record to the app id so a later pull does not
      // rewrite the user id and orphan historical "created by" references.
      if (remoteId.isNotEmpty && clientId != localId) {
        try {
          await dio.patchJson(
            '/api/collections/users/records/$remoteId',
            {'client_id': localId},
            headers: {'Authorization': 'Bearer $token'},
          );
        } on Object catch (error) {
          AppLogger.debug('Could not link staff account: $error');
        }
      }

      return null;
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
  }

  /// Resets a staff member's PocketBase password.
  Future<String?> resetStaffPassword({
    required String localUserId,
    required String newPassword,
  }) async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.isEmpty) {
      return 'Sign in with the school account before resetting a password.';
    }

    final user = await data.users.findById(localUserId);
    if (user == null) return 'That account no longer exists.';

    try {
      final remoteId = await _remoteUserId(user, token);
      if (remoteId == null) {
        return 'This account is not linked to PocketBase yet.';
      }
      await dio.patchJson(
        '/api/collections/users/records/$remoteId',
        {
          'password': newPassword,
          'passwordConfirm': newPassword,
          'must_change_password': true,
        },
        headers: {'Authorization': 'Bearer $token'},
      );
      await data.users.setLocalPassword(
        localUserId,
        PasswordHasher.hash(newPassword),
      );
      return null;
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
  }

  /// Finds the PocketBase record behind a local user.
  Future<String?> _remoteUserId(AppUser user, String token) async {
    final recordId = user.id;
    if (recordId.isEmpty) return null;

    try {
      final body = await dio.getJson(
        '/api/collections/users/records/$recordId',
        headers: {'Authorization': 'Bearer $token'},
      );
      return body['id']?.toString();
    } on Object {
      // The local id is usually a client_id, not a PocketBase id. Search for it.
    }

    try {
      final body = await dio.getJson(
        '/api/collections/users/records',
        query: {
          'filter': "client_id = '$recordId' || email = '${user.email}'",
          'perPage': 1,
        },
        headers: {'Authorization': 'Bearer $token'},
      );
      final items = body['items'];
      if (items is List && items.isNotEmpty && items.first is Map) {
        return (items.first as Map)['id']?.toString();
      }
    } on Object catch (error) {
      AppLogger.debug('Could not find remote staff account: $error');
    }
    return null;
  }

  Future<AuthResult> _adopt(CloudAccount account, {String? password}) async {
    final roleCode =
        UserRoleCode.tryFromStorage(account.role) ?? UserRoleCode.viewer;
    final role = await _ensureRole(roleCode, account.permissions);
    if (role == null) {
      return const AuthResult.failure(
        'This installation has no roles. Reinstall or reset the database.',
      );
    }

    final school = await _ensureSchool(account);
    final displayName = account.displayName.trim().isEmpty
        ? account.email
        : account.displayName;
    final handle = account.email.trim().toLowerCase();
    final now = DateTime.now().toUtc();

    var user =
        await data.users.findByUsername(handle) ??
        await data.users.findOneBy('email', handle);
    final localId =
        user?.id ??
        (account.clientId.isNotEmpty ? account.clientId : account.recordId);

    if (localId.isEmpty) {
      return const AuthResult.failure(
        'The server returned an account without an id.',
      );
    }

    await data.users.applyRemote({
      'id': localId,
      'username': handle.isEmpty ? localId : handle,
      'full_name': displayName,
      'role_id': role.id,
      'email': account.email,
      'phone': user?.phone ?? '',
      'department': user?.department ?? '',
      'is_active': 1,
      'must_change_password': account.mustChangePassword ? 1 : 0,
      'last_login_at': now.toIso8601String(),
      'created_at': (user?.createdAt ?? now).toIso8601String(),
      'updated_at': now.toIso8601String(),
      'sync_state': SyncState.synced.storageKey,
    });

    user = await data.users.findById(localId);
    if (user == null) {
      return const AuthResult.failure(
        'The local account could not be created.',
      );
    }

    if (password != null && password.isNotEmpty) {
      await data.users.setLocalPassword(user.id, PasswordHasher.hash(password));
    }
    await data.users.recordLogin(user.id);
    await data.users.setMustChangePassword(user.id, account.mustChangePassword);

    await data.school.putSetting(AuthStorageKeys.email, account.email);
    await data.school.putSetting(AuthStorageKeys.token, account.token);
    await data.school.putSetting(AuthStorageKeys.userId, user.id);
    await data.school.putSetting(AuthStorageKeys.schoolId, account.schoolId);

    await _linkRemoteUser(account, user.id, displayName);

    // Keep the shell's school state in step with PocketBase.
    if (school != null) {
      AppLogger.debug('Signed in to ${school.name} (${school.code})');
    }

    return AuthResult.success(user, role);
  }

  Future<Role?> _ensureRole(
    UserRoleCode code,
    Set<String> remotePermissions,
  ) async {
    var role = await data.roles.findByCode(code.storageKey);
    if (role == null) {
      return null;
    }
    if (remotePermissions.isNotEmpty &&
        !setEquals(role.permissions, remotePermissions)) {
      role = role.copyWith(
        permissions: remotePermissions,
        updatedAt: DateTime.now().toUtc(),
      );
      await data.roles.save(role);
    }
    return role;
  }

  Future<School?> _ensureSchool(CloudAccount account) async {
    if (account.schoolId.isEmpty) return data.school.current();
    try {
      final body = await dio.getJson(
        '/api/collections/schools/records/${account.schoolId}',
        headers: {'Authorization': 'Bearer ${account.token}'},
      );
      final existing = await data.school.current();
      final id =
          existing?.id ??
          (body['client_id']?.toString().isNotEmpty == true
              ? body['client_id'].toString()
              : account.schoolId);
      final createdAt =
          _date(body['created_at']) ??
          _date(body['created']) ??
          DateTime.now().toUtc();
      final updatedAt =
          _date(body['updated_at']) ?? _date(body['updated']) ?? createdAt;
      final school = School(
        id: id,
        name: body['name']?.toString() ?? existing?.name ?? '',
        code: body['code']?.toString() ?? existing?.code ?? '',
        type: SchoolType.fromStorage(
          body['type']?.toString() ?? existing?.type.storageKey ?? 'combined',
        ),
        district: body['district']?.toString() ?? '',
        sector: body['sector']?.toString() ?? '',
        cell: body['cell']?.toString() ?? '',
        village: body['village']?.toString() ?? '',
        phone: body['phone']?.toString() ?? '',
        email: body['email']?.toString() ?? '',
        headTeacherName: body['head_teacher_name']?.toString() ?? '',
        academicYear:
            body['academic_year']?.toString() ??
            AuthService.currentAcademicYear(),
        currency: body['currency']?.toString() ?? 'RWF',
        motto: body['motto']?.toString() ?? '',
        address: body['address']?.toString() ?? '',
        isConfigured: body['is_configured'] == true,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
      await data.school.save(school);
      return school;
    } on Object catch (error) {
      AppLogger.debug('Could not refresh school from PocketBase: $error');
      return data.school.current();
    }
  }

  Future<void> _linkRemoteUser(
    CloudAccount account,
    String localUserId,
    String displayName,
  ) async {
    if (account.recordId.isEmpty) return;
    try {
      await dio.patchJson(
        '/api/collections/users/records/${account.recordId}',
        {
          'client_id': localUserId,
          'full_name': displayName,
          'name': displayName,
          'last_login_at': DateTime.now().toUtc().toIso8601String(),
        },
        headers: {'Authorization': 'Bearer ${account.token}'},
      );
    } on Object catch (error) {
      AppLogger.debug('Could not link the PocketBase user: $error');
    }
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value.replaceFirst(' ', 'T')) : null;

  static String _friendlyAuthError(Object error) {
    final text = error.toString();
    if (text.contains('Failed to authenticate') ||
        text.contains('Wrong email or password')) {
      return 'Wrong email or password.';
    }
    if (text.contains('not linked to a school') ||
        text.contains('not active') ||
        text.contains('not approved')) {
      return 'This account is waiting for a school administrator to approve it.';
    }
    if (text.contains('already exists')) {
      return 'An account with this email already exists.';
    }
    if (text.contains('Could not reach the server')) {
      return 'Could not reach the school server. Check the connection, or use '
          'a local password instead.';
    }
    return text;
  }

  static String deviceName() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return '';
    }
  }
}
