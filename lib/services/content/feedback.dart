import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/config/constants.dart';
import '../../core/errors/exceptions.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import 'app_content.dart' show pickLanguage;

/// What a feedback request asks for.
enum FeedbackKind {
  rating,
  choice,
  yesno,
  text;

  static FeedbackKind? parse(Object? raw) => switch (raw) {
    'rating' => rating,
    'choice' => choice,
    'yesno' => yesno,
    'text' => text,
    _ => null,
  };
}

/// One language's text of a feedback request.
class SurveyText {
  const SurveyText({
    required this.title,
    required this.body,
    this.options = const [],
  });

  final String title;
  final String body;

  /// Choice questions only, in the same order in every language.
  final List<String> options;

  factory SurveyText.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    return SurveyText(
      title: (map['title'] ?? '').toString().trim(),
      body: (map['body'] ?? '').toString().trim(),
      options: [
        for (final o in (map['options'] is List ? map['options'] as List : []))
          if (o.toString().trim().isNotEmpty) o.toString().trim(),
      ],
    );
  }
}

/// A question the panel pops up on screen.
class AppSurvey {
  const AppSurvey({
    required this.id,
    required this.kind,
    required this.translations,
    required this.defaultLanguage,
    this.allowComment = true,
    this.round = 1,
  });

  final String id;
  final FeedbackKind kind;
  final Map<String, SurveyText> translations;
  final String defaultLanguage;
  final bool allowComment;

  /// Bumped by "Ask again" in the panel: each round is asked once per person.
  final int round;

  String get key => '$id@$round';

  String languageFor(List<String> preferred) =>
      pickLanguage(translations.keys, defaultLanguage, preferred);

  SurveyText textFor(List<String> preferred) =>
      translations[languageFor(preferred)]!;

  static AppSurvey? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = FeedbackKind.parse(json['kind']);
    final raw = json['translations'];
    final id = (json['id'] ?? '').toString();
    if (kind == null || raw is! Map || id.isEmpty) return null;
    final translations = <String, SurveyText>{
      for (final entry in raw.entries)
        entry.key.toString().toLowerCase(): SurveyText.fromJson(entry.value),
    }..removeWhere((_, t) => t.title.isEmpty && t.body.isEmpty);
    if (translations.isEmpty) return null;
    if (kind == FeedbackKind.choice &&
        translations.values.any((t) => t.options.length < 2)) {
      return null;
    }
    return AppSurvey(
      id: id,
      kind: kind,
      translations: translations,
      defaultLanguage: (json['defaultLanguage'] ?? 'en')
          .toString()
          .toLowerCase(),
      allowComment: json['allowComment'] != false,
      round: (json['round'] as num?)?.toInt() ?? 1,
    );
  }
}

/// An answer on its way to the server.
class FeedbackAnswer {
  const FeedbackAnswer({
    required this.surveyId,
    required this.payload,
    this.token = '',
  });

  final String surveyId;
  final Map<String, Object?> payload;
  final String token;

  Map<String, Object?> toJson() => {
    'surveyId': surveyId,
    'payload': payload,
    'token': token,
  };

  static FeedbackAnswer? fromJson(Object? json) {
    if (json is! Map || json['payload'] is! Map) return null;
    return FeedbackAnswer(
      surveyId: (json['surveyId'] ?? '').toString(),
      payload: (json['payload'] as Map).cast<String, Object?>(),
      token: (json['token'] ?? '').toString(),
    );
  }
}

/// What this computer remembers about feedback requests, per person:
/// which rounds were answered, which were put off ("Not now") and until when,
/// and answers still waiting to be sent.
class FeedbackMemory {
  const FeedbackMemory({
    this.done = const {},
    this.snoozed = const {},
    this.pending = const [],
  });

  static const FeedbackMemory empty = FeedbackMemory();

  /// `<survey key>|<person>`
  final Set<String> done;
  final Map<String, DateTime> snoozed;
  final List<FeedbackAnswer> pending;

  static String slot(AppSurvey survey, String person) =>
      '${survey.key}|${person.toLowerCase()}';

  /// Whether [survey] should pop up for [person] now.
  bool shouldAsk(AppSurvey survey, String person, DateTime now) {
    final key = slot(survey, person);
    if (done.contains(key)) return false;
    final until = snoozed[key];
    return until == null || !now.isBefore(until);
  }

  FeedbackMemory copyWith({
    Set<String>? done,
    Map<String, DateTime>? snoozed,
    List<FeedbackAnswer>? pending,
  }) => FeedbackMemory(
    done: done ?? this.done,
    snoozed: snoozed ?? this.snoozed,
    pending: pending ?? this.pending,
  );

  factory FeedbackMemory.fromJson(Object? json) {
    if (json is! Map) return empty;
    final snoozed = json['snoozed'];
    return FeedbackMemory(
      done: {
        for (final k in (json['done'] is List ? json['done'] as List : []))
          k.toString(),
      },
      snoozed: {
        if (snoozed is Map)
          for (final e in snoozed.entries)
            if (DateTime.tryParse(e.value.toString()) != null)
              e.key.toString(): DateTime.parse(e.value.toString()),
      },
      pending: [
        for (final a
            in (json['pending'] is List ? json['pending'] as List : []))
          ?FeedbackAnswer.fromJson(a),
      ],
    );
  }

  Map<String, Object?> toJson() {
    final doneList = done.toList();
    return {
      // Bounded: only recent rounds matter.
      'done': doneList.length > 500
          ? doneList.sublist(doneList.length - 500)
          : doneList,
      'snoozed': {
        for (final e in snoozed.entries)
          e.key: e.value.toUtc().toIso8601String(),
      },
      'pending': [for (final a in pending.take(50)) a.toJson()],
    };
  }
}

/// Sends answers and keeps [FeedbackMemory] in `<app support>/content/`.
class FeedbackRepository {
  FeedbackRepository({required this.client, Directory? root})
    : _rootOverride = root;

  static const String answerPath = '/api/v1/app/feedback';
  static const String requestsPath = '/api/v1/app/feedback';

  /// "Not now" puts the popup off for this long.
  static const Duration snoozeFor = Duration(days: 1);

  final DioClient client;
  final Directory? _rootOverride;

  Future<File> get _file async {
    final base = _rootOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'content'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, 'feedback.json'));
  }

  Future<FeedbackMemory> load() async {
    try {
      final file = await _file;
      if (!await file.exists()) return FeedbackMemory.empty;
      return FeedbackMemory.fromJson(jsonDecode(await file.readAsString()));
    } on Object catch (error) {
      AppLogger.debug('Feedback memory unreadable: $error');
      return FeedbackMemory.empty;
    }
  }

  Future<void> save(FeedbackMemory memory) async {
    final file = await _file;
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(memory.toJson()), flush: true);
    await temp.rename(file.path);
  }

  /// Sends one answer. Returns true when the server took it, or refused it
  /// for good (closed or deleted request): either way it is finished. False
  /// means try again later (offline, server trouble).
  Future<bool> send(FeedbackAnswer answer) async {
    try {
      await client.postJson(
        '$answerPath/${Uri.encodeComponent(answer.surveyId)}',
        answer.payload,
        headers: {
          if (answer.token.isNotEmpty)
            'Authorization': 'Bearer ${answer.token}',
        },
      );
      return true;
    } on ServerException catch (error) {
      final code = error.code ?? 0;
      if (code >= 400 && code < 500 && code != 408 && code != 429) {
        AppLogger.info(
          'Feedback answer refused (${error.code}): ${error.message}',
        );
        return true;
      }
      return false;
    } on Object catch (error) {
      AppLogger.debug('Feedback answer not sent yet: $error');
      return false;
    }
  }

  Future<void> sendDirectMessage({
    required String message,
    required String installId,
    required String userId,
    required String userName,
    required String schoolCode,
    required String token,
  }) async {
    await client.postJson(
      requestsPath,
      {
        'message': message.trim(),
        'installId': installId,
        'userId': userId,
        'userName': userName,
        'schoolCode': schoolCode,
        'appVersion': AppConstants.appVersion,
      },
      headers: {
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
    );
  }

  /// Fetches live feedback prompts without refreshing unrelated app content.
  Future<List<AppSurvey>> liveRequests({String schoolCode = ''}) async {
    final response = await client.getJson(
      requestsPath,
      query: {if (schoolCode.isNotEmpty) 'school': schoolCode},
    );
    final raw = response['surveys'];
    if (raw is! List) {
      throw const FormatException('Feedback response has no surveys list.');
    }
    return [for (final item in raw) ?AppSurvey.fromJson(item)];
  }
}
