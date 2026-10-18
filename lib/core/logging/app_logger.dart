import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

/// Thin wrapper around `logger` so the rest of the code never touches the
/// package directly and the output can be tuned in one place.
class AppLogger {
  AppLogger._();

  /// Flutter sets `FLUTTER_TEST` for both `flutter test` and `dart test`, and
  /// the test runner's reporter owns stdout — so keep it quiet there.
  static final bool _isTest =
      Platform.environment.containsKey('FLUTTER_TEST');

  static final Logger _logger = Logger(
    level: _isTest
        ? Level.off
        : (kReleaseMode ? Level.warning : Level.debug),
    printer: PrettyPrinter(
      methodCount: 0,
      errorMethodCount: 8,
      lineLength: 80,
      colors: !kReleaseMode && !_isTest,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
  );

  static void info(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.i(message, error: error, stackTrace: stackTrace);
  }

  static void debug(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.d(message, error: error, stackTrace: stackTrace);
  }

  static void warning(dynamic message,
      {Object? error, StackTrace? stackTrace}) {
    _logger.w(message, error: error, stackTrace: stackTrace);
  }

  static void error(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.e(message, error: error, stackTrace: stackTrace);
  }

  static void success(dynamic message) {
    _logger.i('SUCCESS: $message');
  }
}
