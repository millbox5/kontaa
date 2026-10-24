/// PocketBase auth endpoint paths.
///
/// Kept in one place so the account repository and any future screen agree on
/// where the school account lives. All paths are relative to the configured
/// base URL, which [DioClient] already serves.
class AuthEndpoints {
  AuthEndpoints(this.base);

  final String base;

  String get withPassword => '$base/api/collections/users/auth-with-password';

  String get refresh => '$base/api/collections/users/auth-refresh';

  String get users => '$base/api/collections/users/records';

  String get schoolSignup => '$base/api/rssms/school-signup';
}
