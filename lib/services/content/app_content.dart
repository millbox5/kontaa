import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show TextDirection;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import 'feedback.dart';

export 'feedback.dart';

/// The language to show from those the admin wrote ([available]): the first
/// of [preferred] (exact, then base language, then same base), then the
/// admin's default, then English, then anything.
String pickLanguage(
  Iterable<String> available,
  String defaultLanguage,
  List<String> preferred,
) {
  final keys = available.toList();
  for (final wanted in preferred) {
    final code = wanted.toLowerCase();
    if (keys.contains(code)) return code;
    final base = code.split(RegExp('[-_]')).first;
    if (keys.contains(base)) return base;
    for (final key in keys) {
      if (key.split('-').first == base) return key;
    }
  }
  if (keys.contains(defaultLanguage)) return defaultLanguage;
  if (keys.contains('en')) return 'en';
  return keys.first;
}

/// One language's text of an announcement.
class AnnouncementText {
  const AnnouncementText({required this.title, required this.body});

  final String title;
  final String body;

  factory AnnouncementText.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    return AnnouncementText(
      title: (map['title'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
    );
  }
}

enum AnnouncementKind { info, update, warning, success }

/// A banner pushed from the admin panel, written in one or more languages.
class AppAnnouncement {
  const AppAnnouncement({
    required this.id,
    required this.kind,
    required this.translations,
    required this.defaultLanguage,
    this.linkUrl = '',
    this.linkLabel = '',
    this.dismissible = true,
    this.updatedAt = '',
  });

  final String id;
  final AnnouncementKind kind;
  final Map<String, AnnouncementText> translations;
  final String defaultLanguage;
  final String linkUrl;
  final String linkLabel;
  final bool dismissible;

  /// Part of the dismissal key: editing an announcement shows it again.
  final String updatedAt;

  String get dismissKey => '$id@$updatedAt';

  /// The language to show: the first of [preferred] the admin wrote, then the
  /// admin's default, then English, then anything.
  String languageFor(List<String> preferred) =>
      pickLanguage(translations.keys, defaultLanguage, preferred);

  AnnouncementText textFor(List<String> preferred) =>
      translations[languageFor(preferred)]!;

  static const _rtl = {'ar', 'he', 'fa', 'ur', 'ps', 'yi', 'dv', 'ckb'};

  /// Right-to-left scripts get a mirrored banner.
  static TextDirection directionOf(String language) =>
      _rtl.contains(language.split('-').first)
      ? TextDirection.rtl
      : TextDirection.ltr;

  static AppAnnouncement? fromJson(Object? json) {
    if (json is! Map) return null;
    final raw = json['translations'];
    if (raw is! Map || raw.isEmpty) return null;
    final translations = <String, AnnouncementText>{
      for (final entry in raw.entries)
        entry.key.toString().toLowerCase(): AnnouncementText.fromJson(
          entry.value,
        ),
    };
    final id = (json['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return AppAnnouncement(
      id: id,
      kind: AnnouncementKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => AnnouncementKind.info,
      ),
      translations: translations,
      defaultLanguage: (json['defaultLanguage'] ?? 'en').toString(),
      linkUrl: (json['linkUrl'] ?? '').toString(),
      linkLabel: (json['linkLabel'] ?? '').toString(),
      dismissible: json['dismissible'] != false,
      updatedAt: (json['updatedAt'] ?? '').toString(),
    );
  }
}

/// The dashboard illustration published from the admin panel.
class DashboardIllustration {
  const DashboardIllustration({
    required this.version,
    required this.format,
    this.alt = '',
    this.file,
  });

  final String version;

  /// png, jpg, webp, gif or svg.
  final String format;
  final String alt;

  /// The downloaded copy, once it is on disk.
  final File? file;

  bool get isSvg => format == 'svg';

  DashboardIllustration withFile(File? file) => DashboardIllustration(
    version: version,
    format: format,
    alt: alt,
    file: file,
  );

  static DashboardIllustration? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = (json['version'] ?? '').toString();
    final format = (json['format'] ?? '').toString();
    // Only names the server itself produces end up in a file name.
    if (!RegExp(r'^[a-f0-9]{8,64}$').hasMatch(version) ||
        !const {'png', 'jpg', 'webp', 'gif', 'svg'}.contains(format)) {
      return null;
    }
    return DashboardIllustration(
      version: version,
      format: format,
      alt: (json['alt'] ?? '').toString(),
    );
  }
}

/// Everything the panel pushes into the app, as last seen.
class AppContent {
  const AppContent({
    this.illustration,
    this.announcements = const [],
    this.surveys = const [],
    this.refreshSeconds = 60,
  });

  final DashboardIllustration? illustration;
  final List<AppAnnouncement> announcements;

  /// Feedback requests to pop up, newest first.
  final List<AppSurvey> surveys;
  final int refreshSeconds;

  static const empty = AppContent();

  AppContent copyWith({DashboardIllustration? illustration}) => AppContent(
    illustration: illustration ?? this.illustration,
    announcements: announcements,
    surveys: surveys,
    refreshSeconds: refreshSeconds,
  );

  factory AppContent.fromJson(Map<String, Object?> json) => AppContent(
    illustration: DashboardIllustration.fromJson(json['illustration']),
    announcements: [
      for (final raw in (json['announcements'] as List? ?? const []))
        ?AppAnnouncement.fromJson(raw),
    ],
    surveys: [
      for (final raw in (json['surveys'] as List? ?? const []))
        ?AppSurvey.fromJson(raw),
    ],
    refreshSeconds: ((json['refreshSeconds'] as num?)?.toInt() ?? 60).clamp(
      60,
      3600,
    ),
  );
}

/// Fetches the panel's content and keeps a copy on disk, so the illustration
/// and announcements are there on an offline start too.
///
/// Files, under `<app support>/content/`:
/// * `content.json` — the last answer from the server;
/// * `illustration-<version>.<ext>` — the image (older versions are removed);
/// * `dismissed.json` — announcements closed on this computer.
class AppContentRepository {
  AppContentRepository({required this.client, Directory? root})
    : _rootOverride = root;

  final DioClient client;
  final Directory? _rootOverride;
  Directory? _root;

  static const String contentPath = '/api/v1/app/content';
  static const String illustrationPath = '/api/v1/app/illustration';

  Future<Directory> get root async {
    if (_root != null) return _root!;
    final base = _rootOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'content'));
    await dir.create(recursive: true);
    return _root = dir;
  }

  Future<File> _file(String name) async =>
      File(p.join((await root).path, name));

  Future<File> _imageFile(DashboardIllustration illustration) =>
      _file('illustration-${illustration.version}.${illustration.format}');

  /// The copy saved by the last successful [refresh], with its image if the
  /// image was downloaded. Never throws.
  Future<AppContent> cached() async {
    try {
      final file = await _file('content.json');
      if (!await file.exists()) return AppContent.empty;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, Object?>) return AppContent.empty;
      return await _attachImage(AppContent.fromJson(json));
    } on Object catch (error) {
      AppLogger.debug('Cached app content unreadable: $error');
      return AppContent.empty;
    }
  }

  /// Asks the server, saves the answer and downloads a new illustration.
  /// Throws when the server cannot be reached; the caller keeps the cache.
  Future<AppContent> refresh({String schoolCode = ''}) async {
    final json = await client.getJson(
      contentPath,
      query: {if (schoolCode.isNotEmpty) 'school': schoolCode},
    );
    final content = AppContent.fromJson(json);
    final file = await _file('content.json');
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);

    final illustration = content.illustration;
    if (illustration != null) {
      final image = await _imageFile(illustration);
      if (!await image.exists()) {
        final part = File('${image.path}.part');
        await client.download(
          illustrationPath,
          part.path,
          query: {'v': illustration.version},
        );
        await part.rename(image.path);
      }
    }
    await _removeOldImages(keep: illustration);
    return _attachImage(content);
  }

  Future<AppContent> _attachImage(AppContent content) async {
    final illustration = content.illustration;
    if (illustration == null) return content;
    final image = await _imageFile(illustration);
    return content.copyWith(
      illustration: illustration.withFile(await image.exists() ? image : null),
    );
  }

  Future<void> _removeOldImages({DashboardIllustration? keep}) async {
    final keepName = keep == null
        ? null
        : 'illustration-${keep.version}.${keep.format}';
    await for (final entry in (await root).list()) {
      final name = p.basename(entry.path);
      if (entry is File &&
          name.startsWith('illustration-') &&
          name != keepName) {
        try {
          await entry.delete();
        } on Object {
          // A file still being drawn is removed next time.
        }
      }
    }
  }

  // --------------------------------------------------------------- dismissed

  Future<Set<String>> dismissed() async {
    try {
      final file = await _file('dismissed.json');
      if (!await file.exists()) return {};
      final json = jsonDecode(await file.readAsString());
      return {
        if (json is List)
          for (final key in json) key.toString(),
      };
    } on Object {
      return {};
    }
  }

  Future<void> saveDismissed(Set<String> keys) async {
    // Bounded: only the latest few hundred matter.
    final list = keys.toList();
    final trimmed = list.length > 300 ? list.sublist(list.length - 300) : list;
    await (await _file('dismissed.json')).writeAsString(jsonEncode(trimmed));
  }
}
