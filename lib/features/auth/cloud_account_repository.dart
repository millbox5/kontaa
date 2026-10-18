import 'dart:io';

import 'package:rssms/core/network/auth_endpoints.dart';
import 'package:rssms/core/network/dio_client.dart';
import 'package:rssms/data/local/app_data.dart';
import 'package:rssms/data/local/dao/school_dao.dart';
import 'package:rssms/domain/enums.dart';
import 'package:rssms/services/auth/auth_service.dart';
import 'package:rssms/services/auth/cloud_auth_service.dart';

/// Bridges the cloud account and the local one.
///
/// A user signs in once with an emailed code, the account is written into the
/// local database, and the cloud identity is cached so the next launch can sign
/// the same person in with no network at all. The cached token is what the sync
/// engine will present to the school server later on.
class CloudAccountRepository {
  CloudAccountRepository({required this.data, required this.dio, required this.auth});

  final AppData data;
  final DioClient dio;
  final CloudAuthService auth;

  /// The base URL the DioClient uses; exposed so callers can derive auth-only
  /// endpoint URLs from the same configured base.
  String get baseUrl => dio.baseUrl;

  static const String _tokenKey = 'auth.cloud.token';
  static const String _emailKey = 'auth.cloud.email';

  Future<InstallIdentity> identity() => data.school.installIdentity();

  /// Creates the school record with a cloud sign-in, so a brand-new
  /// installation is set up in one step. A no-op once a school exists.
  Future<void> ensureSchool(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || await data.school.current() != null) return;
    await data.school.create(
      name: trimmed,
      code: AuthService.schoolCodeFor(trimmed),
      type: SchoolType.combined,
      district: '',
      sector: '',
      cell: '',
      village: '',
      phone: '',
      email: '',
      headTeacherName: '',
      academicYear: AuthService.currentAcademicYear(),
      isConfigured: true,
    );
  }

  /// Asks the server to email a sign-in code to [email].
  Future<CloudOtpTicket> requestCode(String email) async {
    final install = await identity();
    return auth.requestCode(
      email: email,
      installId: install.installId,
      deviceName: _deviceName(),
    );
  }

  /// Verifies a code and adopts the account on this installation.
  Future<AuthResult> verify({
    required String email,
    required String code,
  }) async {
    final install = await identity();
    final account = await auth.verifyCode(
      email: email,
      code: code,
      installId: install.installId,
      deviceName: _deviceName(),
    );

    if (account == null) {
      final message = auth.lastMessage.trim();
      return AuthResult.failure(
        message.isEmpty ? 'That code was not accepted.' : message,
      );
    }
    return _adopt(account);
  }

  /// The account that signed in on this installation before, if any.
  ///
  /// This is what makes "sign in once, work offline forever" true: the local
  /// row and its role are enough to open the app with no server in sight.
  Future<AuthResult?> restore() async {
    final email = await data.school.setting(_emailKey);
    if (email == null || email.trim().isEmpty) return null;

    final user = await data.users.findByUsername(email.trim().toLowerCase());
    if (user == null || !user.isActive) return null;

    final role = await data.users.roleFor(user);
    if (role == null) return null;

    return AuthResult.success(user, role);
  }

  /// Confirms that the currently cached cloud identity still matches the
  /// server's view, so a restored offline account is still welcome on this
  /// device. Failure (including being offline) is treated as "still fine";
  /// the local row is the authority for offline sign-in.
  Future<bool> verifyCurrentlySignedIn() async {
    final token = await data.school.setting(_tokenKey);
    if (token == null || token.trim().isEmpty) return true;
    try {
      final endpoints = AuthEndpoints(baseUrl);
      final body = await dio.getJson(endpoints.me, headers: {'Authorization': 'Bearer $token'});
      return body['authenticated'] == true;
    } catch (_) {
      return true;
    }
  }

  /// Clears the cached cloud account. Works offline; the server is only told
  /// when it happens to be reachable.
  Future<void> signOut() async {
    final token = await data.school.setting(_tokenKey);
    if (token != null && token.isNotEmpty) {
      await auth.signOut(token);
    }
    await data.school.removeSetting(_tokenKey);
    await data.school.removeSetting(_emailKey);
  }

  Future<AuthResult> _adopt(CloudAccount account) async {
    final roleCode =
        UserRoleCode.tryFromStorage(account.role) ?? UserRoleCode.viewer;
    final role = await data.roles.findByCode(roleCode.storageKey) ??
        await data.roles.findByCode(UserRoleCode.viewer.storageKey);
    if (role == null) {
      return const AuthResult.failure(
        'This installation has no roles. Reinstall or reset the database.',
      );
    }

    final displayName =
        account.displayName.trim().isEmpty ? account.email : account.displayName;

    var user = await data.users.findByUsername(account.email);
    if (user == null) {
      // No local password: the cloud account is the way in. The empty hash
      // makes the offline password form refuse it instead of accepting any
      // password that happens to match an unset column.
      user = await data.users.createUser(
        username: account.email,
        fullName: displayName,
        roleId: role.id,
        passwordHash: '',
        passwordSalt: '',
        email: account.email,
      );
    } else if (user.roleId != role.id || user.fullName != displayName) {
      user = user.copyWith(
        roleId: role.id,
        fullName: displayName,
        updatedAt: DateTime.now().toUtc(),
      );
      await data.users.save(user);
    }

    await data.users.recordLogin(user.id);
    await data.school.putSetting(_emailKey, account.email);
    await data.school.putSetting(_tokenKey, account.token);

    // Make this local adoption visible to the other devices too. The sync
    // engine picks up any row whose sync_state is not already synced, so this
    // is the same path every other create uses.
    await data.users.save(user);

    return AuthResult.success(user, role);
  }

  static String _deviceName() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return '';
    }
  }
}
