import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/content/content_providers.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/content/app_content.dart';

final feedbackRepositoryProvider = Provider<FeedbackRepository>((ref) {
  return FeedbackRepository(
    client: DioClient(
      config: ref.watch(appConfigProvider),
      timeout: const Duration(seconds: 20),
      tokenProvider: () async {
        final data = await ref.read(appDataProvider.future);
        return data.school.setting(AuthStorageKeys.token);
      },
    ),
  );
});

final feedbackProvider =
    StateNotifierProvider<FeedbackController, FeedbackMemory>((ref) {
      final controller = FeedbackController(
        ref.watch(feedbackRepositoryProvider),
        ref,
        enabled: !Platform.environment.containsKey('FLUTTER_TEST'),
      );
      // Each content refresh is also a moment to deliver answers given offline.
      ref.listen(appContentProvider.select((s) => s.content), (_, _) {
        unawaited(controller.sendPending());
      });
      return controller;
    });

final feedbackRequestsProvider =
    StateNotifierProvider.autoDispose<
      FeedbackRequestController,
      List<AppSurvey>
    >((ref) {
      final controller = FeedbackRequestController(
        ref.watch(feedbackRepositoryProvider),
        schoolCode: () => ref.read(schoolProvider)?.code ?? '',
        enabled: !Platform.environment.containsKey('FLUTTER_TEST'),
      );
      ref.listen(schoolProvider, (previous, next) {
        if (previous?.code != next?.code) unawaited(controller.refresh());
      });
      return controller;
    });

/// Who is answering, as the key for "already answered" on this computer.
String feedbackPerson(WidgetRef ref) {
  final user = ref.read(sessionProvider).user;
  if (user == null) return '';
  return user.email.trim().isNotEmpty ? user.email.trim() : user.id;
}

class FeedbackController extends StateNotifier<FeedbackMemory> {
  FeedbackController(this.repository, this._ref, {bool enabled = true})
    : _enabled = enabled,
      super(FeedbackMemory.empty) {
    if (enabled) unawaited(_start());
  }

  final FeedbackRepository repository;
  final Ref _ref;
  final bool _enabled;
  bool _sending = false;

  /// True once the saved memory is read, so nothing pops up that was already
  /// answered before the app restarted.
  bool loaded = false;

  Future<void> _start() async {
    final memory = await repository.load();
    if (!mounted) return;
    state = memory;
    loaded = true;
    await sendPending();
  }

  Future<void> _save() async {
    try {
      await repository.save(state);
    } on Object catch (error) {
      AppLogger.debug('Feedback memory not saved: $error');
    }
  }

  /// "Not now": ask again tomorrow.
  Future<void> snooze(AppSurvey survey, String person) async {
    state = state.copyWith(
      snoozed: {
        ...state.snoozed,
        FeedbackMemory.slot(survey, person): DateTime.now().add(
          FeedbackRepository.snoozeFor,
        ),
      },
    );
    await _save();
  }

  /// Records the answer as given (it never pops up again) and sends it, now
  /// or as soon as the server can be reached.
  Future<void> submit(
    AppSurvey survey, {
    required String person,
    required String language,
    int? value,
    String comment = '',
  }) async {
    final payload = <String, Object?>{
      'value': ?value,
      'comment': comment.trim(),
      'language': language,
      'appVersion': AppConstants.appVersion,
    };
    var token = '';
    try {
      final data = await _ref.read(appDataProvider.future);
      final identity = await data.school.installIdentity();
      token = (await data.school.setting(AuthStorageKeys.token))?.trim() ?? '';
      final user = _ref.read(sessionProvider).user;
      payload
        ..['installId'] = identity.installId
        ..['userId'] = user?.id ?? person
        ..['userName'] = user?.fullName ?? ''
        ..['schoolCode'] = _ref.read(schoolProvider)?.code ?? '';
    } on Object catch (error) {
      AppLogger.debug('Feedback identity incomplete: $error');
      payload['userId'] = person;
    }
    final answer = FeedbackAnswer(
      surveyId: survey.id,
      payload: payload,
      token: token,
    );
    state = state.copyWith(
      done: {...state.done, FeedbackMemory.slot(survey, person)},
      pending: [...state.pending, answer],
    );
    await _save();
    await sendPending();
  }

  Future<void> sendDirectMessage(String message) async {
    final data = await _ref.read(appDataProvider.future);
    final identity = await data.school.installIdentity();
    final token =
        (await data.school.setting(AuthStorageKeys.token))?.trim() ?? '';
    final user = _ref.read(sessionProvider).user;
    await repository.sendDirectMessage(
      message: message.trim(),
      installId: identity.installId,
      userId: user?.id ?? '',
      userName: user?.fullName ?? '',
      schoolCode: _ref.read(schoolProvider)?.code ?? '',
      token: token,
    );
  }

  /// Delivers answers given while offline. Never throws.
  Future<void> sendPending() async {
    if (!_enabled || _sending || !mounted || state.pending.isEmpty) return;
    _sending = true;
    try {
      final left = <FeedbackAnswer>[];
      for (final answer in state.pending) {
        if (!await repository.send(answer)) left.add(answer);
      }
      if (!mounted) return;
      state = state.copyWith(pending: left);
      await _save();
    } finally {
      _sending = false;
    }
  }
}

class FeedbackRequestController extends StateNotifier<List<AppSurvey>> {
  FeedbackRequestController(
    this.repository, {
    required this.schoolCode,
    this.enabled = true,
  }) : super(const []) {
    if (enabled) {
      unawaited(refresh());
      _timer = Timer.periodic(
        const Duration(seconds: 8),
        (_) => unawaited(refresh()),
      );
    }
  }

  final FeedbackRepository repository;
  final String Function() schoolCode;
  final bool enabled;
  Timer? _timer;
  bool _refreshing = false;

  Future<void> refresh() async {
    if (!enabled || _refreshing || !mounted) return;
    _refreshing = true;
    try {
      state = await repository.liveRequests(schoolCode: schoolCode());
    } on Object catch (error) {
      AppLogger.debug('Feedback requests not refreshed: $error');
    } finally {
      _refreshing = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Watches for a feedback request this person has not answered and pops it
/// up, one at a time, a few seconds after it becomes due.
class FeedbackPromptHost extends ConsumerStatefulWidget {
  const FeedbackPromptHost({super.key});

  @override
  ConsumerState<FeedbackPromptHost> createState() => _FeedbackPromptHostState();
}

class _FeedbackPromptHostState extends ConsumerState<FeedbackPromptHost> {
  Timer? _timer;
  bool _showing = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  AppSurvey? _due() {
    final controller = ref.read(feedbackProvider.notifier);
    if (!controller.loaded) return null;
    final person = feedbackPerson(ref);
    if (person.isEmpty) return null;
    final memory = ref.read(feedbackProvider);
    final now = DateTime.now();
    for (final survey in ref.read(feedbackRequestsProvider)) {
      if (memory.shouldAsk(survey, person, now)) return survey;
    }
    return null;
  }

  void _consider() {
    if (_showing || _timer != null || _due() == null) return;
    // Let the screen settle first; never interrupt the very first frame.
    _timer = Timer(Duration.zero, () async {
      _timer = null;
      final survey = _due();
      if (survey == null || !mounted || _showing) return;
      _showing = true;
      try {
        await showFeedbackDialog(context, survey);
      } finally {
        _showing = false;
      }
      if (mounted) _consider();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(feedbackProvider, (_, _) => _consider());
    ref.listen(feedbackRequestsProvider, (_, _) => _consider());
    ref.listen(
      sessionProvider.select((s) => s.user?.id),
      (_, _) => _consider(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _consider();
    });
    return const SizedBox.shrink();
  }
}

Future<void> showFeedbackDialog(BuildContext context, AppSurvey survey) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => FeedbackDialog(survey: survey),
  );
}

class FeedbackDialog extends ConsumerStatefulWidget {
  const FeedbackDialog({super.key, required this.survey});

  final AppSurvey survey;

  @override
  ConsumerState<FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends ConsumerState<FeedbackDialog> {
  final _comment = TextEditingController();
  int? _value;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  bool get _ready => widget.survey.kind == FeedbackKind.text
      ? _comment.text.trim().isNotEmpty
      : _value != null;

  Future<void> _notNow() async {
    final person = feedbackPerson(ref);
    Navigator.of(context).pop();
    await ref.read(feedbackProvider.notifier).snooze(widget.survey, person);
  }

  Future<void> _send(String language) async {
    final person = feedbackPerson(ref);
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    await ref
        .read(feedbackProvider.notifier)
        .submit(
          widget.survey,
          person: person,
          language: language,
          value: _value,
          comment: _comment.text,
        );
    messenger?.showSnackBar(
      const SnackBar(content: Text('Thank you for your feedback!')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final survey = widget.survey;
    final preferred = ref.watch(preferredLanguagesProvider);
    final language = survey.languageFor(preferred);
    final text = survey.translations[language]!;
    final theme = Theme.of(context);
    final showComment = survey.kind == FeedbackKind.text || survey.allowComment;

    return Directionality(
      textDirection: AppAnnouncement.directionOf(language),
      child: AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.logoGreen.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                LucideIcons.messageSquareHeart,
                color: AppColors.logoGreen,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text.title.isNotEmpty ? text.title : 'Your feedback',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, minWidth: 320),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (text.body.isNotEmpty) ...[
                  Text(text.body, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 16),
                ],
                _answer(text),
                if (showComment) ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _comment,
                    minLines: survey.kind == FeedbackKind.text ? 3 : 2,
                    maxLines: 5,
                    maxLength: 1000,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: survey.kind == FeedbackKind.text
                          ? 'Your answer'
                          : 'Anything to add? (optional)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: _notNow, child: const Text('Not now')),
          FilledButton.icon(
            onPressed: _ready ? () => _send(language) : null,
            icon: const Icon(LucideIcons.send, size: 16),
            label: const Text('Send'),
          ),
        ],
      ),
    );
  }

  Widget _answer(SurveyText text) {
    switch (widget.survey.kind) {
      case FeedbackKind.rating:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var star = 1; star <= 5; star++)
              IconButton(
                tooltip: '$star of 5',
                iconSize: 34,
                onPressed: () => setState(() => _value = star),
                icon: Icon(
                  LucideIcons.star,
                  color: (_value ?? 0) >= star
                      ? AppColors.accent
                      : AppColors.textDisabled,
                  fill: (_value ?? 0) >= star ? 1 : 0,
                ),
              ),
          ],
        );
      case FeedbackKind.yesno:
        return Row(
          children: [
            for (final (label, value) in [('Yes', 1), ('No', 0)]) ...[
              Expanded(
                child: _value == value
                    ? FilledButton(
                        onPressed: () => setState(() => _value = value),
                        child: Text(label),
                      )
                    : OutlinedButton(
                        onPressed: () => setState(() => _value = value),
                        child: Text(label),
                      ),
              ),
              if (value == 1) const SizedBox(width: 12),
            ],
          ],
        );
      case FeedbackKind.choice:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < text.options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ChoiceChip(
                  label: SizedBox(
                    width: double.infinity,
                    child: Text(text.options[i]),
                  ),
                  selected: _value == i,
                  onSelected: (_) => setState(() => _value = i),
                ),
              ),
          ],
        );
      case FeedbackKind.text:
        return const SizedBox.shrink();
    }
  }
}
