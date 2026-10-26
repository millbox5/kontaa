import '../../core/config/env.dart';
import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';

/// A signed-in PocketBase account.
class CloudAccount {
  const CloudAccount({
    required this.email,
    required this.displayName,
    required this.role,
    required this.token,
    this.installId = '',
    this.recordId = '',
    this.schoolId = '',
    this.clientId = '',
    this.permissions = const {},
    this.mustChangePassword = false,
    this.status = '',
    this.verified = false,
  });

  final String email;
  final String displayName;

  /// The server's role code, e.g. `school_admin`.
  final String role;
  final String token;
  final String installId;

  /// PocketBase record id, used for targeted updates (password, profile).
  final String recordId;

  /// PocketBase school record id. The app never sends this on sync; the server
  /// derives the tenant from the authenticated user.
  final String schoolId;

  /// The app's own id for this user, when the account was created by the app.
  final String clientId;

  /// Permission codes granted by the school role.
  final Set<String> permissions;
  final bool mustChangePassword;

  /// PocketBase's account status (`active`, `pending`, `suspended`, `revoked`).
  final String status;

  /// Whether PocketBase considers the address verified. The app additionally
  /// asks for a code the first time an account signs in on an installation,
  /// because a server-side flag alone cannot prove the person at the keyboard
  /// can read that inbox.
  final bool verified;

  factory CloudAccount.fromAuthResponse(
    Map<String, Object?> body, {
    String installId = '',
  }) {
    final record = body['record'] is Map
        ? Map<String, Object?>.from(body['record']! as Map)
        : <String, Object?>{};
    return CloudAccount.fromRecord(
      record,
      token: body['token']?.toString() ?? '',
      installId: installId,
    );
  }

  factory CloudAccount.fromRecord(
    Map<String, Object?> record, {
    required String token,
    String installId = '',
  }) {
    final rawPermissions = record['permissions'];
    final permissions = <String>{
      if (rawPermissions is List)
        for (final value in rawPermissions)
          if (value != null) value.toString(),
    };
    return CloudAccount(
      email: record['email']?.toString() ?? '',
      displayName: (record['full_name'] ?? record['name'] ?? '').toString(),
      role: record['role']?.toString() ?? 'viewer',
      token: token,
      installId: installId,
      recordId: record['id']?.toString() ?? '',
      schoolId: record['school']?.toString() ?? '',
      clientId: record['client_id']?.toString() ?? '',
      permissions: permissions,
      mustChangePassword: record['must_change_password'] == true,
      status: record['status']?.toString() ?? '',
      verified: record['verified'] == true,
    );
  }
}

/// What the server said about an email address.
///
/// `unknown` is deliberately separate from `absent`: a probe that timed out or
/// was refused must not talk the user out of signing in, so the UI only ever
/// acts on a definite answer.
enum AccountExistence {
  exists,
  absent,
  unknown,

  /// The account exists but its owner has not chosen a password yet: an
  /// administrator added them (for example as a department signer).
  needsPassword,
}

/// Talks to PocketBase about school sign-in.
///
/// PocketBase is the only backend: users authenticate against the `users` auth
/// collection, and the same bearer token is used for sync. Nothing here is
/// required to use the app offline; a user who signed in once stays signed in
/// locally.
class CloudAuthService {
  CloudAuthService({required this.client, required this.config});

  final DioClient client;
  final AppConfig config;

  /// Why the last [signIn] failed, for the sign-in screen to show.
  String lastMessage = '';

  /// Authenticates against PocketBase's users collection.
  Future<CloudAccount> signIn({
    required String email,
    required String password,
    String installId = '',
  }) async {
    final body = await client.postJson(
      config.environment.authWithPasswordPath,
      {'identity': email.trim().toLowerCase(), 'password': password},
    );

    final token = body['token']?.toString() ?? '';
    if (token.isEmpty) {
      lastMessage = 'PocketBase did not return a session.';
      throw const ServerException(
        'The server did not return a session. Try again.',
      );
    }

    final account = CloudAccount.fromAuthResponse(body, installId: installId);
    _assertUsable(account);
    lastMessage = '';
    return account;
  }

  /// Creates a school and its first administrator through PocketBase's
  /// self-service route, then signs the administrator in.
  Future<CloudAccount> signUp({
    required String schoolName,
    required String fullName,
    required String email,
    required String password,
    String installId = '',
    String clientId = '',
  }) async {
    await client.postJson(config.environment.schoolSignupPath, {
      'name': schoolName.trim(),
      'full_name': fullName.trim(),
      'email': email.trim().toLowerCase(),
      'password': password,
      'client_id': clientId,
    });

    return signIn(email: email, password: password, installId: installId);
  }

  /// Whether this email already belongs to a cloud account.
  ///
  /// Uses the server's one-bit probe route: an unauthenticated record list is
  /// refused, and an empty list cannot be told apart from a filtered-out
  /// record. Anything but a clean answer is `unknown`, which the UI renders as
  /// no hint at all — a slow or refusing server must never delay signing in.
  Future<AccountExistence> probeExistingAccount(String email) async {
    final identity = email.trim().toLowerCase();
    if (identity.isEmpty) return AccountExistence.unknown;
    try {
      final body = await client
          .postJson(config.environment.accountExistsPath, {'email': identity})
          .timeout(const Duration(seconds: 3));
      final exists = body['exists'];
      if (exists is bool) {
        if (!exists) return AccountExistence.absent;
        return body['needsPassword'] == true
            ? AccountExistence.needsPassword
            : AccountExistence.exists;
      }
      return AccountExistence.unknown;
    } on Object {
      return AccountExistence.unknown;
    }
  }

  /// Refreshes a cached PocketBase token. Returns the new token, or null when
  /// the session has expired and the user must sign in again.
  Future<String?> refresh(String token) async {
    if (token.isEmpty) return null;
    try {
      final body = await client.postJson(
        config.environment.authRefreshPath,
        const <String, Object?>{},
        headers: {'Authorization': 'Bearer $token'},
      );
      final refreshed = body['token']?.toString() ?? '';
      return refreshed.isEmpty ? null : refreshed;
    } on ServerException catch (error) {
      // Only an explicit refusal means the session is dead. A 5xx is the
      // server having a bad day, and must not throw a usable token away.
      final code = error.code;
      return code == 401 || code == 403 ? null : token;
    } on NetworkException {
      // Offline is not the same as expired: keep the existing token.
      return token;
    }
  }

  /// Checks whether a cached token is still accepted by PocketBase.
  Future<bool> isTokenValid(String token) async {
    if (token.isEmpty) return false;
    final refreshed = await refresh(token);
    return refreshed != null && refreshed.isNotEmpty;
  }

  /// PocketBase tokens are stateless, so signing out is a local operation.
  Future<void> signOut(String token) async {
    // Deliberately empty: the token is discarded from local storage by the
    // repository. This method stays so callers do not need to know that.
  }

  void _assertUsable(CloudAccount account) {
    if (account.status.isNotEmpty && account.status != 'active') {
      lastMessage =
          'This account is ${account.status}. Ask a school administrator to '
          'activate it.';
      throw ServerException(lastMessage, 403);
    }
    if (account.schoolId.isEmpty) {
      lastMessage =
          'This account is not linked to a school yet. Ask an administrator '
          'to approve it.';
      throw ServerException(lastMessage, 403);
    }
    if (account.role.isEmpty) {
      lastMessage = 'This account has no role assigned.';
      throw ServerException(lastMessage, 403);
    }
  }
}
