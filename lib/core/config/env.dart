import 'constants.dart';

/// Where the app talks to, per build flavour.
enum Environment {
  development(
    apiBaseUrl: String.fromEnvironment(
      'RSSMS_API_BASE_URL',
      defaultValue: 'http://localhost:8000',
    ),
    label: 'Development',
  ),
  staging(apiBaseUrl: 'https://staging-api.rssms.rw', label: 'Staging'),
  production(
    // PocketBase is the only production backend: auth, data, sync and the
    // admin panel all live in the same deployment.
    apiBaseUrl: 'https://panel.pocketbase.kaascan.com',
    label: 'Production',
  );

  const Environment({required this.apiBaseUrl, required this.label});

  /// Root of the REST API; sync, licence and health all hang off it.
  final String apiBaseUrl;
  final String label;

  bool get isProduction => this == Environment.production;

  /// Endpoints, kept together so a version bump is one edit.
  String get healthPath => '/api/v1/health';
  String get syncPushPath => '/api/v1/sync/push';
  String get syncPullPath => '/api/v1/sync/pull';
  String get licenceValidatePath => '/api/v1/licence/validate';
  String get authWithPasswordPath =>
      '/api/collections/users/auth-with-password';
  String get authRefreshPath => '/api/collections/users/auth-refresh';
  String get schoolSignupPath => '/api/rssms/school-signup';
  String get accountExistsPath => '/api/rssms/account-exists';
  String get usersCollectionPath => '/api/collections/users/records';
  String get schoolsCollectionPath => '/api/collections/schools/records';
  String get appUpdatePath => '/api/v1/app/update';
  String get appDownloadPath => '/api/v1/app/download';

  /// Whether the app must refuse to start without a reachable server.
  ///
  /// Never true: the whole point of this application is that a school with a
  /// flaky connection can still record its stock.
  bool get requiresServer => false;
}

/// Runtime configuration, resolved once at start-up.
class AppConfig {
  const AppConfig({
    this.environment = Environment.production,
    this.apiBaseUrlOverride,
    this.licenceSecret = placeholderLicenceSecret,
  });

  /// The shared signing secret for the older HMAC licence keys. Must match the
  /// value the backend uses, or every such key is refused.
  ///
  /// Override per build with
  /// `--dart-define=RSSMS_LICENCE_SECRET=<value>`. Left at the placeholder,
  /// [AppConfig.usesPlaceholderLicenceSecret] turns the HMAC scheme off for that
  /// build; production issuance is Ed25519 and needs no build-time secret.
  static const String placeholderLicenceSecret =
      'kontaa-dev-licence-secret-change-me';

  /// True when this build was compiled without a real signing secret.
  bool get usesPlaceholderLicenceSecret =>
      licenceSecret.isEmpty || licenceSecret == placeholderLicenceSecret;

  final Environment environment;

  /// Set from `--dart-define=RSSMS_API_BASE_URL=...` so a school or a support
  /// engineer can point one installation at a different server without a
  /// separate build.
  final String? apiBaseUrlOverride;

  /// Secret used to verify licence keys. Injected so it can be overridden at
  /// build time without editing code.
  final String licenceSecret;

  String get apiBaseUrl {
    final base = apiBaseUrlOverride ?? environment.apiBaseUrl;
    // If somehow pointing to localhost in non-dev context, prefer the
    // production PocketBase deployment.
    if (!isDevelopment && base.contains('localhost')) {
      return 'https://panel.pocketbase.kaascan.com';
    }
    return base;
  }

  bool get isDevelopment => environment == Environment.development;

  /// Reads the compile-time overrides.
  factory AppConfig.fromEnvironment({Environment? defaultEnvironment}) {
    const url = String.fromEnvironment('RSSMS_API_BASE_URL');
    const envName = String.fromEnvironment('RSSMS_ENV');
    const secret = String.fromEnvironment(
      'RSSMS_LICENCE_SECRET',
      defaultValue: placeholderLicenceSecret,
    );

    return AppConfig(
      environment:
          _parseEnvironment(envName) ??
          defaultEnvironment ??
          Environment.production,
      apiBaseUrlOverride: url.isEmpty ? null : url,
      licenceSecret: secret,
    );
  }

  static Environment? _parseEnvironment(String name) {
    if (name.isEmpty) return null;
    for (final environment in Environment.values) {
      if (environment.name == name.toLowerCase()) return environment;
    }
    return null;
  }

  @override
  String toString() =>
      'AppConfig(${environment.label}, $apiBaseUrl, v${AppConstants.appVersion})';
}
