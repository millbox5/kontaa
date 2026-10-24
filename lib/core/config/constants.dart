/// Application-wide constants.
///
/// Anything a school might reasonably want to change is a setting in the
/// database instead; these are the values that are baked into the build.
class AppConstants {
  AppConstants._();

  static const String appName = 'kontaa';
  static const String appNameLong = 'Rwandan Schools Stock Management System';

  /// Version of this build, as `x.y.z+build`.
  ///
  /// CI passes `--dart-define=APP_VERSION=` from the git tag so the About
  /// screen, the update check and the release can never drift apart. The
  /// fallback must be kept equal to `version:` in `pubspec.yaml` for local
  /// builds.
  static const String appVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.3.0+1300',
  );

  /// The brand mark shown on the splash, drawer and sign-in screens.
  static const String logoAsset = 'assets/images/logo.png';

  /// Version of the sync protocol, sent with every push so the server can
  /// reject a client it does not understand instead of corrupting data.
  static const int syncProtocolVersion = 1;

  /// Days a school may keep working after the licence expiry date.
  ///
  /// Lives here, not in the evaluator, so the client and the licence server
  /// quote the same number. `LicenceEvaluator.defaultGraceDays` reads it.
  static const int licenceGraceDays = 14;

  /// Warn on the dashboard this many days before expiry.
  static const int licenceWarningDays = 30;

  /// How often the app attempts a background sync, in seconds.
  static const int syncIntervalSeconds = 300;

  /// Records pushed in one request. Small enough that a failure does not have
  /// to be retried as one huge batch on a slow school connection.
  static const int syncBatchSize = 100;

  /// Records pulled in one page.
  static const int syncPullPageSize = 500;

  /// Sign the user out after this long with no interaction.
  static const int sessionIdleMinutes = 30;

  /// Pages default to this many rows before "load more" appears.
  static const int defaultPageSize = 50;

  /// Currency used when a school has not set one during onboarding.
  static const String defaultCurrency = 'RWF';
}
