import 'package:flutter/foundation.dart';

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
    // One unified Python/FastAPI + MySQL backend serves everything: auth,
    // data, sync, realtime, email codes and the activate/deactivate switch.
    // It shims the old PocketBase request paths, so the app talks to a single
    // host. (PocketBase and the old kontaa.service licence host are retired.)
    apiBaseUrl: 'https://api.kontaa.kaascan.com',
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
  String get licenceActivatePath => '/api/v1/licence/activate';
  String get licenceHeartbeatPath => '/api/v1/licence/heartbeat';
  String get licenceConfigPath => '/api/v1/licence/config';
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
    this.licenceApiBaseUrlOverride,
    this.licenceSecret = placeholderLicenceSecret,
    this.allowLocalVerificationFallback = false,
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

  /// Optional override for the server-managed licensing API. The production
  /// app still talks to PocketBase for auth and sync, so the licensing
  /// authority can live at a different host. Set with
  /// `--dart-define=RSSMS_LICENCE_API_BASE_URL=...`.
  final String? licenceApiBaseUrlOverride;

  /// Secret used to verify licence keys. Injected so it can be overridden at
  /// build time without editing code.
  final String licenceSecret;

  /// Lets a debug build use the local Python backend for verification even
  /// when auth and sync point at production PocketBase.
  ///
  /// Opt-in for debug builds only, with
  /// `--dart-define=RSSMS_LICENCE_LOCAL=true`. Without it a debug build uses
  /// the deployed licence service like a release build, so licensing and
  /// payments work without running `uvicorn` on this machine.
  final bool allowLocalVerificationFallback;

  String get apiBaseUrl {
    // An explicit override is a deliberate choice — a debug build pointed at a
    // local backend, or a school pointed at its own server. Rewriting it would
    // silently send the request somewhere else; that is how licence calls
    // ended up at PocketBase and answered 404.
    final override = apiBaseUrlOverride?.trim();
    if (override != null && override.isNotEmpty) return override;

    final base = environment.apiBaseUrl;
    // Only the built-in default is guarded: a shipped build must never talk to
    // a developer's machine by accident.
    if (!isDevelopment && base.contains('localhost')) {
      return 'https://api.kontaa.kaascan.com';
    }
    return base;
  }

  bool get isDevelopment => environment == Environment.development;

  /// Base URL of the licensing authority.
  ///
  /// Falls back to [apiBaseUrl] so a development server that hosts both the
  /// old and new endpoints needs no extra configuration. Production builds use
  /// [productionLicenceBaseUrl]: PocketBase is not the licensing authority, and
  /// pointing activations at it answers 404.
  String get licenceApiBaseUrl {
    final explicit = licenceApiBaseUrlOverride;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim().replaceAll(RegExp(r'/+$'), '');
    }
    if (isDevelopment) return apiBaseUrl;
    // A debug build keeps auth and sync on production PocketBase, but the
    // licensing authority runs locally. Falling through to PocketBase would
    // answer every activation with its 404, which the client can only report
    // as "the server could not be reached".
    if (allowLocalVerificationFallback) return localVerificationBaseUrl;
    if (environment == Environment.production) {
      return productionLicenceBaseUrl;
    }
    return apiBaseUrl;
  }

  /// Base URL of the email-verification service, or null when this build has
  /// no verification service to talk to.
  ///
  /// Verification codes are issued by the Python backend that also handles
  /// licensing, not by PocketBase. A development build falls back to
  /// [apiBaseUrl] because `uvicorn` serves both; a debug build pointed at
  /// production uses the local backend ([localVerificationBaseUrl]) while auth
  /// and sync keep talking to PocketBase. A release build uses
  /// [productionLicenceBaseUrl], so codes never land on PocketBase's 404.
  String? get verificationApiBaseUrl {
    final explicit = licenceApiBaseUrlOverride;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim().replaceAll(RegExp(r'/+$'), '');
    }
    if (isDevelopment) return apiBaseUrl;
    if (allowLocalVerificationFallback) return localVerificationBaseUrl;
    if (environment == Environment.production) {
      return productionLicenceBaseUrl;
    }
    return null;
  }

  /// The Python backend that answers the activation check and issues email
  /// codes. It is now the same deployment as [apiBaseUrl] — auth and sync no
  /// longer live anywhere else — but the constant is kept so the licensing
  /// client has an explicit base it can be pointed at independently.
  static const String productionLicenceBaseUrl =
      'https://api.kontaa.kaascan.com';

  /// Where `uvicorn` listens during development. Android emulators reach the
  /// host through a different address, so those runs still need an explicit
  /// `RSSMS_LICENCE_API_BASE_URL`.
  static const String localVerificationBaseUrl = 'http://localhost:8000';

  /// A copy pointed at another host, used by the licensing client.
  AppConfig copyWith({String? apiBaseUrlOverride}) => AppConfig(
    environment: environment,
    apiBaseUrlOverride: apiBaseUrlOverride ?? this.apiBaseUrlOverride,
    licenceApiBaseUrlOverride: licenceApiBaseUrlOverride,
    licenceSecret: licenceSecret,
    allowLocalVerificationFallback: allowLocalVerificationFallback,
  );

  /// The same configuration, addressed to the host that publishes builds.
  ///
  /// Releases are uploaded to the licensing service, not to PocketBase, and
  /// only that service answers `/api/v1/app/update` and `/api/v1/app/download`.
  /// Asking the sync server for them is a 404 on every install.
  AppConfig get updateServerConfig =>
      copyWith(apiBaseUrlOverride: licenceApiBaseUrl);

  /// Reads the compile-time overrides.
  factory AppConfig.fromEnvironment({Environment? defaultEnvironment}) {
    const url = String.fromEnvironment('RSSMS_API_BASE_URL');
    const envName = String.fromEnvironment('RSSMS_ENV');
    const secret = String.fromEnvironment(
      'RSSMS_LICENCE_SECRET',
      defaultValue: placeholderLicenceSecret,
    );


    const licenceUrl = String.fromEnvironment('RSSMS_LICENCE_API_BASE_URL');
    const localLicence = bool.fromEnvironment('RSSMS_LICENCE_LOCAL');


    return AppConfig(
      environment:
          _parseEnvironment(envName) ??
          defaultEnvironment ??
          Environment.production,
      apiBaseUrlOverride: url.isEmpty ? null : url,
      licenceApiBaseUrlOverride: licenceUrl.isEmpty ? null : licenceUrl,
      licenceSecret: secret,
      allowLocalVerificationFallback: kDebugMode && localLicence,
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
