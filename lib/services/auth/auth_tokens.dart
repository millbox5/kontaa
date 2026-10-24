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
}
