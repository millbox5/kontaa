/// Keys for the cached PocketBase session kept in the local settings table.
///
/// They live in one place so the sync transport and the account repository
/// cannot drift apart and leave a valid token unused.
class AuthStorageKeys {
  AuthStorageKeys._();

  static const String token = 'auth.cloud.token';
  static const String email = 'auth.cloud.email';
  static const String userId = 'auth.cloud.user_id';
  static const String schoolId = 'auth.cloud.school_id';

  /// This device's seat on the server, sent with every sync.
  static const String sessionId = 'auth.cloud.session_id';

  /// The cloud school this installation's data belongs to. Unlike [schoolId]
  /// it survives sign-out: a computer holding one school's records must never
  /// be signed into another school, or the two would mix on the next sync.
  static const String tenantSchoolId = 'tenant.cloud_school_id';

  /// Prefix for the wrong-password counter kept per username.
  static const String failedLoginPrefix = 'auth.failed_login.';

  /// Prefix for the per-address flag set once an email code was accepted on
  /// this installation. Stored per address, not per device token, so signing
  /// out and back in does not ask for a second code.
  static const String emailVerifiedPrefix = 'auth.email_verified.';
}
