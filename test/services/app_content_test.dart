import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/services/content/app_content.dart';

/// Answers /api/v1/app/content with [content] and the image with [image].
class _ContentServer implements HttpClientAdapter {
  _ContentServer(this.content);

  Map<String, Object?> content;
  final Uint8List image = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
  final List<RequestOptions> requests = [];
  bool offline = false;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (offline) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    if (options.path.endsWith('/illustration')) {
      return ResponseBody.fromBytes(
        image,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(content),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

Map<String, Object?> _announcement({
  String id = 'a1',
  String updatedAt = '2026-12-09T10:00:00Z',
  bool dismissible = true,
}) => {
  'id': id,
  'kind': 'update',
  'translations': {
    'en': {'title': 'New version', 'body': 'Version 1.8 is out.'},
    'rw': {'title': 'Verisiyo nshya', 'body': 'Verisiyo 1.8 yasohotse.'},
    'fr-ca': {'title': 'Nouvelle version', 'body': ''},
  },
  'defaultLanguage': 'rw',
  'linkUrl': 'https://kontaa.rw/news',
  'linkLabel': 'Read more',
  'dismissible': dismissible,
  'updatedAt': updatedAt,
};

void main() {
  group('AppAnnouncement', () {
    final a = AppAnnouncement.fromJson(_announcement())!;

    test('picks the computer language, then the admin default', () {
      expect(a.languageFor(['rw-rw', 'rw']), 'rw');
      expect(a.languageFor(['en-us']), 'en');
      expect(a.languageFor(['fr-fr', 'fr']), 'fr-ca'); // same base language
      expect(a.languageFor(['de-de', 'de']), 'rw'); // default
      expect(a.textFor(['sw']).title, 'Verisiyo nshya');
    });

    test('mirrors right-to-left languages', () {
      expect(AppAnnouncement.directionOf('ar'), TextDirection.rtl);
      expect(AppAnnouncement.directionOf('ar-eg'), TextDirection.rtl);
      expect(AppAnnouncement.directionOf('rw'), TextDirection.ltr);
    });

    test('ignores malformed entries', () {
      expect(AppAnnouncement.fromJson({'id': 'x', 'translations': {}}), isNull);
      expect(AppAnnouncement.fromJson('nonsense'), isNull);
      final unknownKind = AppAnnouncement.fromJson({
        ..._announcement(),
        'kind': 'party',
      })!;
      expect(unknownKind.kind, AnnouncementKind.info);
    });

    test('an edit changes the dismissal key', () {
      final edited = AppAnnouncement.fromJson(
        _announcement(updatedAt: '2026-12-10T08:00:00Z'),
      )!;
      expect(edited.dismissKey, isNot(a.dismissKey));
    });
  });

  test('illustration names only what the server produces', () {
    expect(
      DashboardIllustration.fromJson({'version': '../../etc', 'format': 'png'}),
      isNull,
    );
    expect(
      DashboardIllustration.fromJson({'version': 'abcdef12', 'format': 'exe'}),
      isNull,
    );
    expect(
      DashboardIllustration.fromJson({
        'version': 'abcdef12',
        'format': 'svg',
      })!.isSvg,
      isTrue,
    );
  });

  group('AppContentRepository', () {
    late Directory dir;
    late _ContentServer server;
    late AppContentRepository repo;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kontaa-content-');
      server = _ContentServer({
        'illustration': {
          'version': 'abcdef1234567890',
          'format': 'png',
          'alt': 'Art',
        },
        'announcements': [_announcement()],
        'refreshSeconds': 120,
      });
      final dio = Dio()..httpClientAdapter = server;
      repo = AppContentRepository(
        client: DioClient(config: const AppConfig(), dio: dio),
        root: dir,
      );
    });

    tearDown(() => dir.delete(recursive: true));

    test('refresh downloads the image once and caches everything', () async {
      expect((await repo.cached()).illustration, isNull);

      final fresh = await repo.refresh(schoolCode: 'GS-KIGALI');
      expect(fresh.refreshSeconds, 120);
      expect(fresh.announcements.single.linkLabel, 'Read more');
      final file = fresh.illustration!.file!;
      expect(await file.readAsBytes(), server.image);
      expect(server.requests.first.queryParameters['school'], 'GS-KIGALI');

      await repo.refresh();
      final imageRequests = server.requests.where(
        (r) => r.path.endsWith('/illustration'),
      );
      expect(imageRequests, hasLength(1)); // same version: not downloaded again

      server.offline = true;
      final cached = await repo.cached();
      expect(cached.illustration!.file!.path, file.path);
      expect(cached.announcements.single.id, 'a1');
      await expectLater(repo.refresh(), throwsA(anything));
    });

    test('a new version replaces the old image file', () async {
      final first = await repo.refresh();
      server.content = {
        ...server.content,
        'illustration': {'version': '1111222233334444', 'format': 'svg'},
      };
      final second = await repo.refresh();
      expect(await first.illustration!.file!.exists(), isFalse);
      expect(
        p(second.illustration!.file!),
        'illustration-1111222233334444.svg',
      );

      server.content = {...server.content, 'illustration': null};
      final none = await repo.refresh();
      expect(none.illustration, isNull);
      expect(
        dir
            .listSync(recursive: true)
            .map(p)
            .where((n) => n.startsWith('illustration-')),
        isEmpty,
      );
    });

    test('dismissals survive a restart', () async {
      await repo.saveDismissed({'a1@2026-12-09T10:00:00Z'});
      expect(await repo.dismissed(), {'a1@2026-12-09T10:00:00Z'});
    });
  });
}

String p(FileSystemEntity entity) => entity.uri.pathSegments.last;
