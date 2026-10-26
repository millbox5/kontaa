import 'dart:convert';

import '../../data/local/app_data.dart';
import '../../domain/enums.dart';
import '../../domain/models/school.dart';
import '../../domain/models/user.dart';
import '../../core/security/password_hasher.dart';
import 'auth_tokens.dart';

/// The result of a sign-in attempt.
class AuthResult {
  const AuthResult._(
    this.user,
    this.role,
    this.message, {
    this.activeDevice,
    this.workspaceId,
  });

  const AuthResult.success(AppUser user, Role role) : this._(user, role, null);

  const AuthResult.failure(String message) : this._(null, null, message);

  /// The account is live on another computer; the user may take over.
  const AuthResult.sessionConflict(String message, {required String device})
    : this._(null, null, message, activeDevice: device);

  /// The account belongs to another school's database on this computer:
  /// switch to [workspaceId] and sign in again there.
  const AuthResult.otherSchool(String workspaceId)
    : this._(
        null,
        null,
        'This account belongs to another school on this computer.',
        workspaceId: workspaceId,
      );

  final AppUser? user;
  final Role? role;
  final String? message;

  /// Set when sign-in must continue in another school's database.
  final String? workspaceId;

  bool get needsOtherSchool => workspaceId != null;

  /// Set when sign-in stopped because the account is in use elsewhere.
  final String? activeDevice;

  bool get isSessionConflict => activeDevice != null;

  bool get isSuccess => user != null && role != null;
}

/// Signs users in against the local database.
///
/// The device is the authority for credentials: a school must be able to sign
/// in with no server in sight, so the password hash stored locally is what is
/// checked. Password material never leaves the device (see [UserDao]).
class AuthService {
  AuthService(this.data);

  final AppData data;

  /// True once at least one account exists, i.e. onboarding has run.
  Future<bool> hasUsers() async => (await data.users.activeCount()) > 0;

  /// The configured school, or null before onboarding created one.
  Future<School?> currentSchool() => data.school.current();

  Future<AuthResult> signIn({
    required String username,
    required String password,
  }) async {
    final handle = username.trim().toLowerCase();
    if (handle.isEmpty || password.isEmpty) {
      return const AuthResult.failure('Enter your username and password.');
    }

    final locked = await _lockedFor(handle);
    if (locked != null) return AuthResult.failure(locked);

    final user = await data.users.findByUsername(handle);
    if (user == null || user.deletedAt != null) {
      return AuthResult.failure(await _recordFailure(handle));
    }
    if (!user.isActive) {
      return const AuthResult.failure(
        'This account has been disabled. Ask an administrator.',
      );
    }

    final storedHash = user.passwordHash;
    if (storedHash == null || storedHash.isEmpty) {
      return const AuthResult.failure(
        'This account has no password yet. Sign in with the school account '
        '(your email) to choose one.',
      );
    }
    if (!PasswordHasher.verify(password, storedHash)) {
      return AuthResult.failure(await _recordFailure(handle));
    }
    await data.school.removeSetting(_failureKey(handle));

    // A hash written by an older cost factor is upgraded on the way in, so the
    // stored format never drifts from the current one.
    if (PasswordHasher.iterationsOf(storedHash) !=
        PasswordHasher.defaultIterations) {
      await data.users.setPassword(
        user.id,
        passwordHash: PasswordHasher.hash(password),
        passwordSalt: '',
      );
    }

    final role = await data.users.roleFor(user);
    if (role == null) {
      return const AuthResult.failure(
        'This account has no role assigned. Ask an administrator to fix it.',
      );
    }

    await data.users.recordLogin(user.id);
    return AuthResult.success(user, role);
  }

  // ------------------------------------------------------- password guessing

  /// Wrong passwords allowed before the account is paused.
  static const int freeAttempts = 5;

  static String _failureKey(String handle) =>
      '${AuthStorageKeys.failedLoginPrefix}$handle';

  /// After [freeAttempts] wrong passwords, sign-in for that username pauses:
  /// one minute, then doubling with each further mistake, up to 30 minutes.
  /// Kept in the local database, so it works offline and survives restarts.
  Future<String?> _lockedFor(String handle) async {
    final state = await _failures(handle);
    final until = state.$2;
    if (until == null || !DateTime.now().toUtc().isBefore(until)) return null;
    final minutes = until.difference(DateTime.now().toUtc()).inSeconds / 60;
    final wait = minutes < 1 ? 'a minute' : '${minutes.ceil()} minutes';
    return 'Too many wrong passwords. Try again in $wait.';
  }

  Future<String> _recordFailure(String handle) async {
    final (count, _) = await _failures(handle);
    final next = count + 1;
    DateTime? until;
    if (next >= freeAttempts) {
      final minutes = 1 << (next - freeAttempts).clamp(0, 5);
      until = DateTime.now().toUtc().add(
        Duration(minutes: minutes > 30 ? 30 : minutes),
      );
    }
    await data.school.putSetting(
      _failureKey(handle),
      jsonEncode({'count': next, 'until': until?.toIso8601String()}),
    );
    if (until != null) {
      return 'Too many wrong passwords. Sign-in for this account is paused '
          'for a while; try again later.';
    }
    final left = freeAttempts - next;
    return left <= 2
        ? 'Unknown username or wrong password. $left '
              'attempt${left == 1 ? '' : 's'} left before sign-in pauses.'
        : 'Unknown username or wrong password.';
  }

  Future<(int, DateTime?)> _failures(String handle) async {
    try {
      final raw = await data.school.setting(_failureKey(handle));
      if (raw == null) return (0, null);
      final json = jsonDecode(raw) as Map<String, Object?>;
      return (
        (json['count'] as num?)?.toInt() ?? 0,
        DateTime.tryParse(json['until']?.toString() ?? ''),
      );
    } on Object {
      return (0, null);
    }
  }

  /// Creates the school row and its first administrator.
  ///
  /// Called from the first-run screen when the database has no accounts yet.
  Future<AuthResult> createFirstAdministrator({
    required String schoolName,
    required String fullName,
    required String username,
    required String password,
    SchoolType schoolType = SchoolType.combined,
  }) async {
    final name = schoolName.trim();
    final handle = username.trim().toLowerCase();

    if (name.isEmpty) {
      return const AuthResult.failure('Enter the school name.');
    }
    if (fullName.trim().isEmpty) {
      return const AuthResult.failure('Enter the administrator\'s full name.');
    }
    if (handle.isEmpty) {
      return const AuthResult.failure('Choose a username.');
    }
    if (password.length < 8) {
      return const AuthResult.failure(
        'Use at least 8 characters for the password.',
      );
    }
    if (await data.users.findByUsername(handle) != null) {
      return const AuthResult.failure('That username is already taken.');
    }

    final role = await data.roles.findByCode(
      UserRoleCode.schoolAdmin.storageKey,
    );
    if (role == null) {
      return const AuthResult.failure(
        'The administrator role is missing from this installation.',
      );
    }

    if (await data.school.current() == null) {
      await data.school.create(
        name: name,
        code: schoolCodeFor(name),
        type: schoolType,
        district: '',
        sector: '',
        cell: '',
        village: '',
        phone: '',
        email: '',
        headTeacherName: fullName.trim(),
        academicYear: currentAcademicYear(),
        isConfigured: true,
      );
    }

    final stored = PasswordHasher.hash(password);
    final user = await data.users.createUser(
      username: handle,
      fullName: fullName.trim(),
      roleId: role.id,
      passwordHash: stored,
      passwordSalt: stored.split(r'$')[2],
    );

    return AuthResult.success(user, role);
  }

  /// A stable, human-readable school code derived from the school's name.
  static String schoolCodeFor(String name) {
    final letters = name
        .toUpperCase()
        .replaceAll(RegExp('[^A-Z0-9 ]'), '')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .map((word) => word[0])
        .join();
    final stamp = DateTime.now().millisecondsSinceEpoch % 10000;
    final prefix = letters.isEmpty ? 'SCH' : letters;
    return '$prefix-${stamp.toString().padLeft(4, '0')}';
  }

  /// Rwandan academic year runs September to August.
  static String currentAcademicYear() {
    final now = DateTime.now();
    final start = now.month >= 9 ? now.year : now.year - 1;
    return '$start-${start + 1}';
  }
}
