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

  /// Square brand mark, used where a compact logo fits better than the
  /// full lock-up (the verification dialog and the code email).
  static const String markAsset = 'assets/images/app_icon_256.png';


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

  /// How often the app checks whether a server-licence heartbeat is due.
  ///
  /// The server supplies the actual interval; this is only the local polling
  /// cadence, deliberately short enough that a reconnect is noticed without
  /// waking the radio constantly.
  static const int licenceHeartbeatCheckSeconds = 15 * 60;

  /// Fallbacks used before the server has told us its policy.
  static const int licenceHeartbeatIntervalSeconds = 6 * 3600;
  static const int licenceHeartbeatGraceSeconds = 48 * 3600;

  /// Tolerance when comparing the wall clock with the last server timestamp.
  static const int licenceClockSkewSeconds = 5 * 60;

  /// How long the splash screen waits for SQLite to open and migrate.
  ///
  /// First-run seeding writes the role catalogue, which can take longer than a
  /// few seconds on a slow school computer. This is a sanity limit, not a
  /// performance target; a timeout would make the app unusable even though the
  /// database is about to open successfully.
  static const int databaseOpenTimeoutSeconds = 30;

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
