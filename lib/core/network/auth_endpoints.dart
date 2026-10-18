/// Auth endpoint paths used by [CloudAccountRepository] to confirm a cached
/// token is still good "the user he created be verified" without inventing a
/// new transport. All paths are relative to the configured base URL, which
/// [DioClient] already serves.
class AuthEndpoints {
  AuthEndpoints(this.base);

  final String base;

  String get me => '$base/api/v1/auth/me';

  String get signOut => '$base/api/v1/auth/sign-out';
}
