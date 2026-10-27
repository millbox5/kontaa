import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/security/password_hasher.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/dao/school_dao.dart';
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/services/auth/auth_service.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';

/// What the verification service said after a code was requested.
class VerificationCodeTicket {
  const VerificationCodeTicket({
    required this.delivery,
    required this.expiresInSeconds,
    this.message = '',
    this.devCode,
  });

  /// `email` when the message really went out, `console` when the server only
  /// logged it (a development server with no SMTP relay).
  final String delivery;
  final int expiresInSeconds;
  final String message;

  /// Present only on a non-production server with no mail relay, so a local
  /// test can finish the flow. Never set by a production deployment.
  final String? devCode;

  bool get emailed => delivery == 'email';
}

/// The verification calls the sign-in and staff screens need.
///
/// Kept separate from [CloudAccountRepository] so the dialogs that drive the
/// flow can be tested without a database or an HTTP client.
abstract interface class EmailVerifier {
  Future<bool> isEmailVerifiedLocally(String email);

  Future<void> markEmailVerifiedLocally(String email);

  Future<VerificationCodeTicket> requestVerificationCode({
    required String email,
    String purpose = 'verify_email',
    String name = '',
  });

  Future<String?> verifyEmailCode({
    required String email,
    required String code,
  });
}

/// Bridges the PocketBase account and the local one.
///
/// A user signs in once against PocketBase, the account is written into the
/// local database, and the session is cached so the next launch can sign the
/// same person in with no network at all. The cached bearer token is what the
/// sync engine presents to PocketBase.
class CloudAccountRepository implements EmailVerifier {
  CloudAccountRepository({
    required this.data,
    required this.dio,
    required this.auth,
    this.config = const AppConfig(),
    this.registry,
  });

  final AppData data;

  /// Which school database belongs to which school on this computer. The app
  /// passes the real one; without it (tests, tools) there is one database and
  /// another school's account is refused rather than mixed in.
  final WorkspaceRegistry? registry;

  /// Which school database belongs to which school on this computer. Null
  /// where it cannot be read (some tests): one database, as before.
  Future<WorkspaceRegistry?> _workspaces() async => registry;

  final DioClient dio;
  final CloudAuthService auth;
  final AppConfig config;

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
  ///
  /// When the account is live on another computer the result is a
  /// [AuthResult.sessionConflict]; calling again with [takeOver] ends that
  /// other session and signs in here.
  Future<AuthResult> signIn({
    required String email,
    required String password,
    bool takeOver = false,
  }) async {
    final install = await identity();
    try {
      final account = await auth.signIn(
        email: email,
        password: password,
        installId: install.installId,
      );
      final elsewhere = await _routeToSchool(account);
      if (elsewhere != null) return elsewhere;

      final seat = await _startSeat(account.token, install, force: takeOver);
      if (seat.conflictMessage != null) {
        return AuthResult.sessionConflict(
          seat.conflictMessage!,
          device: seat.device ?? 'another computer',
        );
      }
      final result = await _adopt(account, password: password);
      if (result.isSuccess) {
        await _storeSeat(seat.sessionId);
        await _recordWorkspace(account, result);
      }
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
      final elsewhere = await _routeToSchool(account);
      if (elsewhere != null) return elsewhere;
      final seat = await _startSeat(account.token, install, force: true);
      final result = await _adopt(account, password: password);
      if (result.isSuccess) {
        await _storeSeat(seat.sessionId);
        await _recordWorkspace(account, result);
      }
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
    if (role == null) {
      // Role missing - still return success so user can sign in offline
      // Role will be assigned/administrator can fix from the UI
      AppLogger.warning('Role missing for user ${user.id} during restore; continuing without role');
      return AuthResult.success(user, null);
    }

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
      if (refreshed == null) {
        // The server refused the token outright. But before clearing, try
        // re-authentication with stored credentials since the email is cached.
        final email = await data.school.setting(AuthStorageKeys.email);
        if (email != null && email.trim().isNotEmpty) {
          AppLogger.info('Token refresh failed, attempting re-authentication for $email');
          // Try to re-sign in with the cached email
          try {
            final result = await signIn(
              email: email.trim(),
              password: '',
            );
            if (result.isSuccess) {
              // Sign-in succeeded - store the new token
              await data.school.putSetting(AuthStorageKeys.token, result.user!.passwordHash);
              await _storeSeat(result.sessionId ?? '');
              await _recordWorkspace(result.user!, result.role!);
              return true;
            }
          } catch (e) {
            AppLogger.debug('Re-authentication failed: $e');
          }
        }
        // The server refused the token outright. Keeping it would leave every
        // sync answering 401 while the app still looked signed in, so the
        // cloud half of the session goes; the person stays signed in locally.
        await _forgetCloudSession();
        return false;
      }
      if (refreshed != token) {
        await data.school.putSetting(AuthStorageKeys.token, refreshed);
      }
      return true;
    } on Object {
      return true;
    }
  }

  /// Forgets the PocketBase token and the server ids that came with it.
  ///
  /// The cached email is kept on purpose: it is what [restore] uses to open
  /// the app offline, so the person stays signed in on this device and only
  /// has to sign in again to reach the server.
  Future<void> _forgetCloudSession() async {
    await data.school.removeSetting(AuthStorageKeys.token);
    await data.school.removeSetting(AuthStorageKeys.userId);
    await data.school.removeSetting(AuthStorageKeys.schoolId);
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
      await _endSeat(token);
    }
    await data.school.removeSetting(AuthStorageKeys.sessionId);
    // NOTE: We preserve email here - it's needed for restore() below
    // await data.school.removeSetting(AuthStorageKeys.email);
    await data.school.removeSetting(AuthStorageKeys.userId);
    await data.school.removeSetting(AuthStorageKeys.schoolId);
  }

  // ------------------------------------------------------------------ seats

  /// Picks the database an account's school lives in on this computer.
  ///
  /// Returns null to carry on in the open database (it is this school's, or
  /// a fresh one that now becomes this school's). Returns
  /// [AuthResult.otherSchool] when another school owns the open database:
  /// the caller switches and signs in again there, so two schools' records
  /// never share a file.
  Future<AuthResult?> _routeToSchool(CloudAccount account) async {
    if (account.schoolId.isEmpty) return null;
    final registry = await _workspaces();
    // Installs from before the binding existed still remember the last cloud
    // school that signed in; that school owns the records already here.
    final tenant = await data.school.setting(AuthStorageKeys.tenantSchoolId);
    final lastCloudSchool = await data.school.setting(AuthStorageKeys.schoolId);
    final bound = (tenant != null && tenant.isNotEmpty)
        ? tenant
        : lastCloudSchool;

    if (registry == null) {
      // No registry: the one-database rule. Never mix schools.
      if (bound == null || bound.isEmpty) {
        await data.school.putSetting(
          AuthStorageKeys.tenantSchoolId,
          account.schoolId,
        );
        return null;
      }
      return bound == account.schoolId
          ? null
          : const AuthResult.failure(
              'This computer holds another school\'s records.',
            );
    }

    final active = await registry.active();
    final owner = await registry.forSchool(account.schoolId);
    if (owner != null && owner.id != data.workspaceId) {
      return AuthResult.otherSchool(owner.id);
    }
    if (bound == null || bound.isEmpty || bound == account.schoolId) {
      await data.school.putSetting(
        AuthStorageKeys.tenantSchoolId,
        account.schoolId,
      );
      await registry.recordAccount(
        active.id,
        handles: const [],
        schoolId: account.schoolId,
      );
      return null;
    }
    // The open database is another school's: give this school its own.
    final created = await registry.ensureForSchool(account.schoolId, '');
    return AuthResult.otherSchool(created.id);
  }

  /// Remembers that this account signs in to this database, so an offline
  /// sign-in later opens the right school.
  Future<void> _recordWorkspace(CloudAccount account, AuthResult result) async {
    final registry = await _workspaces();
    if (registry == null) return;
    final school = await data.school.current();
    await registry.recordAccount(
      data.workspaceId,
      handles: [account.email, result.user?.username ?? ''],
      schoolId: account.schoolId,
      schoolName: school?.name,
    );
  }

  /// Claims this device's seat. Never blocks sign-in on a server that does
  /// not know about seats yet, or on a network hiccup.
  Future<_Seat> _startSeat(
    String token,
    InstallIdentity install, {
    required bool force,
  }) async {
    try {
      final body = await dio.postJson(
        '/api/v1/session/start',
        {
          'installId': install.installId,
          'deviceLabel': _deviceLabel(),
          'appVersion': AppConstants.appVersion,
          'force': force,
        },
        headers: {'Authorization': 'Bearer $token'},
      );
      return _Seat(sessionId: body['sessionId']?.toString());
    } on ServerException catch (error) {
      if (error.code == 409) {
        final device = RegExp(
          r'signed in on (.+)\.$',
        ).firstMatch(error.message)?.group(1);
        return _Seat(conflictMessage: error.message, device: device);
      }
      AppLogger.info('Seat not claimed (${error.code}): ${error.message}');
      return const _Seat();
    } on Object catch (error) {
      AppLogger.info('Seat not claimed: $error');
      return const _Seat();
    }
  }

  Future<void> _storeSeat(String? sessionId) async {
    if (sessionId == null || sessionId.isEmpty) {
      await data.school.removeSetting(AuthStorageKeys.sessionId);
    } else {
      await data.school.putSetting(AuthStorageKeys.sessionId, sessionId);
    }
  }

  Future<void> _endSeat(String token) async {
    final sessionId = await data.school.setting(AuthStorageKeys.sessionId);
    if (sessionId == null || sessionId.isEmpty) return;
    try {
      await dio.postJson(
        '/api/v1/session/end',
        const {},
        headers: {
          'Authorization': 'Bearer $token',
          'X-Kontaa-Session': sessionId,
        },
      );
    } on Object {
      // Offline sign-out still works; the seat goes stale on the server.
    }
  }

  static String _deviceLabel() {
    try {
      return Platform.localHostname;
    } on Object {
      return 'Kontaa device';
    }
  }

  /// Whether this installation currently has a PocketBase bearer token.
  Future<bool> hasCloudSession() async {
    final token = await data.school.setting(AuthStorageKeys.token);
    return token != null && token.trim().isNotEmpty;
  }

  // ------------------------------------------------------- email verification

  String _verifiedKey(String email) =>
      '${AuthStorageKeys.emailVerifiedPrefix}${email.trim().toLowerCase()}';

  /// Whether this address already passed the code check on this installation.
  ///
  /// The flag is per address rather than per session: signing out and back in
  /// should not send a second code, but a different person on the same machine
  /// still has to prove they can read their inbox.
  @override
  Future<bool> isEmailVerifiedLocally(String email) async {
    if (email.trim().isEmpty) return true;
    return (await data.school.setting(_verifiedKey(email))) == '1';
  }

  @override
  Future<void> markEmailVerifiedLocally(String email) async {
    if (email.trim().isEmpty) return;
    await data.school.putSetting(_verifiedKey(email), '1');
  }

  /// Asks the verification service to email a six-digit code.
  ///
  /// The account service lives on the Python backend, not PocketBase, so the
  /// request uses [AppConfig.verificationApiBaseUrl] rather than [baseUrl].
  /// A release build that never configured that URL has no verification
  /// service; sending the request to PocketBase would only produce a 404.
  @override
  Future<VerificationCodeTicket> requestVerificationCode({
    required String email,
    String purpose = 'verify_email',
    String name = '',
  }) async {
    final service = config.verificationApiBaseUrl;
    if (service == null) {
      throw const ServerException(
        'This build has no email verification service '
        'configured. Ask your administrator to point the app at the Kontaa '
        'verification server.',
      );
    }

    final address = email.trim().toLowerCase();
    try {
      final body = await dio.postJson(
        '$service/api/v1/auth/request-verification',
        {'email': address, 'purpose': purpose, 'name': name.trim()},
      );
      return VerificationCodeTicket(
        delivery: body['delivery']?.toString() ?? 'email',
        expiresInSeconds: (body['expiresInSeconds'] as num?)?.toInt() ?? 300,
        message: body['message']?.toString() ?? '',
        devCode: body['devCode']?.toString(),
      );
    } on ServerException catch (error) {
      if (error.code == 404) {
        throw const ServerException(
          'This server cannot send verification emails yet. Ask your '
          'administrator to update it.',
          404,
        );
      }
      throw ServerException(_friendlyAuthError(error), error.code);
    } on Object catch (error) {
      throw ServerException(_friendlyAuthError(error));
    }
  }

  /// Checks a code. Returns null when it was accepted, otherwise the reason.
  @override
  Future<String?> verifyEmailCode({
    required String email,
    required String code,
  }) async {
    final service = config.verificationApiBaseUrl;
    if (service == null) {
      return 'This build has no email verification service configured.';
    }

    final address = email.trim().toLowerCase();
    try {
      final body = await dio.postJson(
        '${config.verificationApiBaseUrl}/api/v1/auth/verify-email',
        {'email': address, 'code': code.trim()},
      );
      if (body['verified'] == true) return null;
      final message = body['message']?.toString() ?? '';
      return message.isEmpty ? 'That code is not correct.' : message;
    } on ServerException catch (error) {
      if (error.code == 404) {
        return 'This server cannot check email codes yet.';
      }
      return _friendlyAuthError(error);
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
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

    // A PocketBase user with no school is refused at sign-in, so the staff
    // account must be linked to this school as it is created. The value is the
    // school record id from the administrator's own sign-in response.
    final schoolId =
        (await data.school.setting(AuthStorageKeys.schoolId))?.trim() ?? '';
    if (schoolId.isEmpty) {
      return 'Sign in with the school account again before adding staff.';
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
          'school': schoolId,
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
    } on ServerException catch (error) {
      // PocketBase answers 404 when a collection rule refuses the write, which
      // reads like a broken URL to the person filling in the form.
      if (error.code == 404) {
        return 'The school server would not accept a new account for this '
            'school. Sign out and sign in with the school account again, then '
            'retry.';
      }
      return _friendlyAuthError(error);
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
        // The logo lives in a file next to the database. Signing in again
        // must not lose it: keep this computer's copy unless the school
        // shared one on the server.
        logoPath: await _logoFrom(body['logo'], existing?.logoPath),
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

  /// Sets the password of the account behind [email], proven by the emailed
  /// [code]. Used for a first sign-in (an administrator added the person) and
  /// for a forgotten password. Returns null on success, else the reason.
  Future<String?> choosePassword({
    required String email,
    required String code,
    required String password,
  }) async {
    try {
      await dio.postJson('/api/v1/auth/password', {
        'email': email.trim().toLowerCase(),
        'code': code.trim(),
        'password': password,
      });
      // The local copy, if any, must accept the new password offline too.
      final local = await data.users.findByEmail(email);
      if (local != null) {
        await data.users.setLocalPassword(
          local.id,
          PasswordHasher.hash(password),
        );
        await data.users.setMustChangePassword(local.id, false);
      }
      return null;
    } on ServerException catch (error) {
      if (error.code == 404 && error.message.contains('No account')) {
        return error.message;
      }
      if (error.code == 404) {
        return 'The school server cannot set passwords yet. Ask your '
            'administrator to update it.';
      }
      return _friendlyAuthError(error);
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
  }

  /// Sends the signed-in user's signature (a base64 PNG, or '' to remove it)
  /// to the school server. Returns null on success, else the reason.
  Future<String?> uploadSignature(String signature) async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.isEmpty) {
      return 'Sign in with your school account to share the signature.';
    }
    try {
      await dio.postJson(
        '/api/v1/me/signature',
        {'signature': signature},
        headers: {'Authorization': 'Bearer $token'},
      );
      return null;
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
  }

  /// Sends the school's letterhead (logo and address lines) to the server so
  /// every computer of the school prints the same page. Returns null on
  /// success, else the reason.
  Future<String?> uploadLetterhead(School school) async {
    final token = await data.school.setting(AuthStorageKeys.token);
    if (token == null || token.isEmpty) {
      return 'Sign in with the school account to share the letterhead.';
    }
    String? logo;
    final path = school.logoPath ?? '';
    if (path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        logo = base64Encode(await file.readAsBytes());
      }
    }
    try {
      await dio.postJson(
        '/api/v1/school/letterhead',
        {
          'name': school.name,
          'district': school.district,
          'sector': school.sector,
          'cell': school.cell,
          'village': school.village,
          'phone': school.phone,
          'email': school.email,
          'logo': ?logo,
        },
        headers: {'Authorization': 'Bearer $token'},
      );
      return null;
    } on Object catch (error) {
      return _friendlyAuthError(error);
    }
  }

  Future<String?> _logoFrom(Object? remote, String? current) async {
    final text = remote?.toString() ?? '';
    if (text.isEmpty) return current;
    return await _storeLogo(text) ?? current;
  }

  /// Writes a logo downloaded from the server next to the database and
  /// returns its path.
  Future<String?> _storeLogo(String base64Logo) async {
    try {
      final bytes = base64Decode(base64Logo);
      final support = await getApplicationSupportDirectory();
      final branding = await Directory(
        '${support.path}${Platform.pathSeparator}branding',
      ).create(recursive: true);
      final jpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
      final target = File(
        '${branding.path}${Platform.pathSeparator}'
        'school_logo_${data.workspaceId}.${jpeg ? 'jpg' : 'png'}',
      );
      await target.writeAsBytes(bytes, flush: true);
      return target.path;
    } on Object catch (error) {
      AppLogger.debug('Could not store the school logo: $error');
      return null;
    }
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value.replaceFirst(' ', 'T')) : null;

  static String _friendlyAuthError(Object error) {
    // A typed exception already carries a sentence meant for the user; its
    // `toString` adds a class name and status code that must not leak into the
    // dialog or the snackbar.
    final text = error is AppException ? error.message : error.toString();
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

/// The outcome of claiming a seat.
class _Seat {
  const _Seat({this.sessionId, this.conflictMessage, this.device});

  final String? sessionId;

  /// Set when the account is live on another computer.
  final String? conflictMessage;
  final String? device;
}
