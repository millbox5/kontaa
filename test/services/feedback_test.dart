import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/features/content/feedback_prompt.dart';
import 'package:kontaa/services/content/app_content.dart';

class _Server implements HttpClientAdapter {
  int status = 200;
  bool offline = false;
  final List<RequestOptions> requests = [];
  final List<Object?> bodies = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      final bytes = await requestStream.expand((c) => c).toList();
      bodies.add(jsonDecode(utf8.decode(bytes)));
    }
    if (offline) {
      throw DioException.connectionError(requestOptions: options, reason: 'x');
    }
    return ResponseBody.fromString(
      jsonEncode(
        status == 200
            ? options.path == '/api/v1/app/feedback'
                  ? {
                      'surveys': [
                        _survey(),
                      ],
                    }
                  : {'ok': true}
            : {'detail': 'closed'},
      ),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

Map<String, Object?> _survey({String kind = 'rating', int round = 1}) => {
  'id': 's1',
  'kind': kind,
  'translations': {
    'en': {
      'title': 'How is Kontaa?',
      'body': 'Tell us.',
      if (kind == 'choice') 'options': ['Reports', 'Mobile'],
    },
    'rw': {
      'title': 'Kontaa imeze ite?',
      'body': '',
      if (kind == 'choice') 'options': ['Raporo', 'Telefone'],
    },
  },
  'defaultLanguage': 'en',
  'allowComment': true,
  'round': round,
};

void main() {
  group('AppSurvey', () {
    test('parses, picks the language and ignores bad entries', () {
      final survey = AppSurvey.fromJson(_survey())!;
      expect(survey.kind, FeedbackKind.rating);
      expect(survey.key, 's1@1');
      expect(survey.textFor(['rw-RW']).title, 'Kontaa imeze ite?');
      expect(survey.textFor(['fr']).title, 'How is Kontaa?');

      expect(AppSurvey.fromJson({'id': 'x', 'kind': 'poll'}), isNull);
      expect(
        AppSurvey.fromJson({
          ..._survey(kind: 'choice'),
          'translations': {
            'en': {
              'title': 'One option only',
              'options': ['A'],
            },
          },
        }),
        isNull,
      );
      final content = AppContent.fromJson({
        'surveys': [_survey(), 'junk'],
      });
      expect(content.surveys.single.id, 's1');
    });
  });

  group('FeedbackMemory', () {
    test('answered, snoozed and a new round', () {
      final survey = AppSurvey.fromJson(_survey())!;
      final now = DateTime(2026, 12, 9, 12);
      var memory = FeedbackMemory.empty;
      expect(memory.shouldAsk(survey, 'a@s.rw', now), isTrue);

      memory = memory.copyWith(
        snoozed: {
          FeedbackMemory.slot(survey, 'A@s.rw'): now.add(
            const Duration(days: 1),
          ),
        },
      );
      expect(memory.shouldAsk(survey, 'a@s.rw', now), isFalse);
      expect(memory.shouldAsk(survey, 'b@s.rw', now), isTrue);
      expect(
        memory.shouldAsk(survey, 'a@s.rw', now.add(const Duration(days: 2))),
        isTrue,
      );

      memory = memory.copyWith(done: {FeedbackMemory.slot(survey, 'b@s.rw')});
      expect(memory.shouldAsk(survey, 'b@s.rw', now), isFalse);
      // "Ask again" in the panel is a new round: asked once more.
      final again = AppSurvey.fromJson(_survey(round: 2))!;
      expect(memory.shouldAsk(again, 'b@s.rw', now), isTrue);

      final restored = FeedbackMemory.fromJson(
        jsonDecode(jsonEncode(memory.toJson())),
      );
      expect(restored.shouldAsk(survey, 'b@s.rw', now), isFalse);
      expect(restored.shouldAsk(survey, 'a@s.rw', now), isFalse);
    });
  });

  group('FeedbackRepository', () {
    late _Server server;
    late FeedbackRepository repository;
    late Directory dir;

    setUp(() async {
      server = _Server();
      dir = await Directory.systemTemp.createTemp('kontaa_feedback');
      final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = server;
      repository = FeedbackRepository(
        client: DioClient(config: const AppConfig(), dio: dio),
        root: dir,
      );
    });

    tearDown(() => dir.delete(recursive: true));

    const answer = FeedbackAnswer(
      surveyId: 's1',
      payload: {'value': 4, 'installId': 'i1', 'userId': 'u1'},
      token: 'tok',
    );

    test('sends with the sign-in and reports success', () async {
      expect(await repository.send(answer), isTrue);
      expect(server.requests.single.path, '/api/v1/app/feedback/s1');
      expect(server.requests.single.headers['Authorization'], 'Bearer tok');
      expect((server.bodies.single as Map)['value'], 4);
    });

    test('fetches feedback prompts independently for the selected school', () async {
      final prompts = await repository.liveRequests(schoolCode: 'GSK');
      expect(prompts.single.id, 's1');
      expect(server.requests.single.path, '/api/v1/app/feedback');
      expect(server.requests.single.queryParameters['school'], 'GSK');
    });

    test('offline keeps it for later; a closed request drops it', () async {
      server.offline = true;
      expect(await repository.send(answer), isFalse);
      server
        ..offline = false
        ..status = 410;
      expect(await repository.send(answer), isTrue);
    });

    test('memory survives a restart', () async {
      final memory = FeedbackMemory(done: {'s1@1|a'}, pending: [answer]);
      await repository.save(memory);
      final loaded = await repository.load();
      expect(loaded.done, {'s1@1|a'});
      expect(loaded.pending.single.payload['value'], 4);
    });
  });

  testWidgets('the popup needs an answer before Send', (tester) async {
    final survey = AppSurvey.fromJson(_survey())!;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: FeedbackDialog(survey: survey)),
        ),
      ),
    );
    expect(find.text('How is Kontaa?'), findsOneWidget);
    FilledButton send() => tester.widget<FilledButton>(
      find.ancestor(of: find.text('Send'), matching: find.byType(FilledButton)),
    );
    expect(send().onPressed, isNull);
    await tester.tap(find.byTooltip('4 of 5'));
    await tester.pump();
    expect(send().onPressed, isNotNull);
    expect(find.text('Not now'), findsOneWidget);
  });
}
