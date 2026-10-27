import 'dart:io';

import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/network/dio_client.dart';

enum UpdatePlatform { windows, linux, macos, android, ios, unknown }

String _platformName(UpdatePlatform p) => switch (p) {
  UpdatePlatform.windows => 'windows',
  UpdatePlatform.linux => 'linux',
  UpdatePlatform.macos => 'macos',
  UpdatePlatform.android => 'android',
  UpdatePlatform.ios => 'ios',
  UpdatePlatform.unknown => 'unknown',
};

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.upToDate,
    required this.currentVersion,
    required this.platform,
    this.latestVersion,
    this.filename,
    this.downloadUrl,
    this.size,
    this.sha256,
    this.publishedAt,
    this.notes,
    this.message = '',
  });

  final bool upToDate;
  final String currentVersion;
  final String platform;
  final String? latestVersion;
  final String? filename;
  final String? downloadUrl;
  final int? size;
  final String? sha256;
  final String? publishedAt;
  final String? notes;
  final String message;

  factory AppUpdateInfo.fromJson(Map<String, Object?> json) {
    String s(Object? v) => v?.toString() ?? '';
    int? i(Object? v) {
      if (v is num) return v.toInt();
      final parsed = int.tryParse(s(v));
      return parsed;
    }

    return AppUpdateInfo(
      upToDate: json['upToDate'] == true,
      currentVersion: s(json['currentVersion']),
      platform: s(json['platform']),
      latestVersion:
          json['latestVersion'] is String &&
              (json['latestVersion'] as String).isNotEmpty
          ? (json['latestVersion'] as String)
          : null,
      filename: json['filename'] as String?,
      downloadUrl: json['downloadUrl'] as String?,
      size: i(json['size']),
      sha256: json['sha256'] as String?,
      publishedAt: json['publishedAt'] as String?,
      notes: json['notes'] as String?,
      message: s(json['message']),
    );
  }
}

class AppUpdateService {
  AppUpdateService({required this.client, AppConfig? config})
    : _config = config ?? const AppConfig();

  final DioClient client;
  final AppConfig _config;

  static UpdatePlatform currentPlatform() {
    if (Platform.isWindows) return UpdatePlatform.windows;
    if (Platform.isLinux) return UpdatePlatform.linux;
    if (Platform.isMacOS) return UpdatePlatform.macos;
    if (Platform.isAndroid) return UpdatePlatform.android;
    if (Platform.isIOS) return UpdatePlatform.ios;
    return UpdatePlatform.unknown;
  }

  Future<AppUpdateInfo> check({
    String? platform,
    String currentVersion = AppConstants.appVersion,
  }) async {
    final p = platform ?? _platformName(currentPlatform());
    final json = await client.getJson(
      _config.environment.appUpdatePath,
      query: {'platform': p, 'currentVersion': currentVersion},
    );
    return AppUpdateInfo.fromJson(json);
  }

  Future<String> download(
    AppUpdateInfo info, {
    required String directory,
    void Function(int received, int total)? onProgress,
  }) async {
    final filename = info.filename;
    if (filename == null || filename.isEmpty) {
      throw const NetworkException(
        'This update has no download file to fetch.',
      );
    }
    final separator = Platform.pathSeparator;
    final savePath = directory.endsWith(separator)
        ? '$directory$filename'
        : '$directory$separator$filename';
    try {
      await client.download(
        _config.environment.appDownloadPath,
        savePath,
        query: {'file': filename},
        onProgress: onProgress,
      );
    } on UpdateFileNotFound {
      throw UpdateFileNotFound(filename);
    }
    return savePath;
  }
}
