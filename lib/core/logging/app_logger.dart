import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Thin wrapper around `logger` so the rest of the code never touches the
/// package directly and the output can be tuned in one place.
class AppLogger {
  AppLogger._();

  /// Flutter sets `FLUTTER_TEST` for both `flutter test` and `dart test`, and
  /// the test runner's reporter owns stdout — so keep it quiet there.
  static final bool _isTest = Platform.environment.containsKey('FLUTTER_TEST');

  static Directory? _logDirectory;

  /// Where `kontaa-YYYY-MM-DD.log` files are kept, once [initFileSink] ran.
  static Directory? get logDirectory => _logDirectory;

  static Logger _logger = _consoleLogger();

  static Logger _consoleLogger() => Logger(
    level: _isTest ? Level.off : (kReleaseMode ? Level.warning : Level.debug),
    printer: PrettyPrinter(
      methodCount: 0,
      errorMethodCount: 8,
      lineLength: 80,
      colors: !kReleaseMode && !_isTest,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
  );

  /// Attaches an append-only daily log file under the app-support directory.
  ///
  /// Logging is a nice-to-have: any failure here is swallowed rather than
  /// allowed to stop the app from launching. Tests never touch the disk.
  static Future<void> initFileSink() async {
    if (_isTest) return;
    try {
      final support = await getApplicationSupportDirectory();
      final logs = Directory(p.join(support.path, 'Kontaa', 'logs'));
      await logs.create(recursive: true);
      _logDirectory = logs;

      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      for (final entry in logs.listSync()) {
        if (entry is File && entry.statSync().modified.isBefore(cutoff)) {
          try {
            entry.deleteSync();
          } catch (_) {
            // A locked old file is not worth failing startup over.
          }
        }
      }

      final day = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      final file = File(p.join(logs.path, 'kontaa-$day.log'));
      if (file.existsSync() && file.statSync().size > 5 * 1024 * 1024) {
        await file.delete();
      }
      final sink = file.openWrite(mode: FileMode.append);

      _logger = Logger(
        level: kReleaseMode ? Level.warning : Level.debug,
        printer: PrettyPrinter(
          methodCount: 0,
          errorMethodCount: 8,
          lineLength: 120,
          colors: false,
          dateTimeFormat: DateTimeFormat.dateAndTime,
        ),
        output: MultiOutput([ConsoleOutput(), _FileOutput(sink)]),
      );
    } catch (_) {
      // No file logging on this platform; console keeps working.
    }
  }

  static void info(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.i(message, error: error, stackTrace: stackTrace);
  }

  static void debug(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.d(message, error: error, stackTrace: stackTrace);
  }

  static void warning(
    dynamic message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    _logger.w(message, error: error, stackTrace: stackTrace);
  }

  static void error(dynamic message, {Object? error, StackTrace? stackTrace}) {
    _logger.e(message, error: error, stackTrace: stackTrace);
  }

  static void success(dynamic message) {
    _logger.i('SUCCESS: $message');
  }
}

class _FileOutput extends LogOutput {
  _FileOutput(this._sink);

  final IOSink _sink;

  @override
  void output(OutputEvent event) {
    for (final line in event.lines) {
      _sink.writeln(line);
    }
  }

  @override
  Future<void> destroy() async {
    await _sink.flush();
    await _sink.close();
  }
}
