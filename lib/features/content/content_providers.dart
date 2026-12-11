import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/content/app_content.dart';

/// What the panel has pushed, plus what this computer has closed.
class AppContentState {
  const AppContentState({
    this.content = AppContent.empty,
    this.dismissed = const {},
    this.loaded = false,
  });

  final AppContent content;
  final Set<String> dismissed;

  /// True once the on-disk copy has been read, so the dashboard does not flash
  /// the default illustration before showing the published one.
  final bool loaded;

  /// Announcements still to show, newest first.
  List<AppAnnouncement> get visible => [
    for (final a in content.announcements)
      if (!a.dismissible || !dismissed.contains(a.dismissKey)) a,
  ];

  AppContentState copyWith({
    AppContent? content,
    Set<String>? dismissed,
    bool? loaded,
  }) => AppContentState(
    content: content ?? this.content,
    dismissed: dismissed ?? this.dismissed,
    loaded: loaded ?? this.loaded,
  );
}

final appContentRepositoryProvider = Provider<AppContentRepository>((ref) {
  return AppContentRepository(
    client: DioClient(
      config: ref.watch(appConfigProvider),
      timeout: const Duration(seconds: 20),
    ),
  );
});

/// The languages to show announcements in, most preferred first: the
/// computer's own languages (the app UI itself stays English).
final preferredLanguagesProvider = Provider<List<String>>((ref) {
  final locales = PlatformDispatcher.instance.locales;
  return [
    for (final locale in locales) ...[
      locale.toLanguageTag().toLowerCase(),
      locale.languageCode.toLowerCase(),
    ],
  ];
});

final appContentProvider =
    StateNotifierProvider<AppContentController, AppContentState>((ref) {
      final controller = AppContentController(
        ref.watch(appContentRepositoryProvider),
        schoolCode: () => ref.read(schoolProvider)?.code ?? '',
        // Widget tests never reach the network or the disk (the same rule as
        // AppLogger); they see the bundled illustration and no banner.
        enabled: !Platform.environment.containsKey('FLUTTER_TEST'),
      );
      // A different school may have its own announcements.
      ref.listen(schoolProvider, (previous, next) {
        if (previous?.code != next?.code) unawaited(controller.refresh());
      });
      return controller;
    });

class AppContentController extends StateNotifier<AppContentState> {
  AppContentController(
    this.repository, {
    required this.schoolCode,
    bool enabled = true,
  }) : _enabled = enabled,
       super(const AppContentState()) {
    if (enabled) {
      unawaited(_start());
    } else {
      state = state.copyWith(loaded: true);
    }
  }

  final AppContentRepository repository;
  final String Function() schoolCode;
  final bool _enabled;
  Timer? _timer;
  bool _refreshing = false;

  Future<void> _start() async {
    final cached = await repository.cached();
    final dismissed = await repository.dismissed();
    if (!mounted) return;
    state = state.copyWith(content: cached, dismissed: dismissed, loaded: true);
    await refresh();
  }

  /// Asks the server now; offline simply keeps what is shown.
  Future<void> refresh() async {
    if (!_enabled || _refreshing || !mounted) return;
    _refreshing = true;
    try {
      final fresh = await repository.refresh(schoolCode: schoolCode());
      if (mounted) state = state.copyWith(content: fresh, loaded: true);
    } on Object catch (error) {
      AppLogger.debug('App content not refreshed: $error');
    } finally {
      _refreshing = false;
      _schedule();
    }
  }

  void _schedule() {
    if (!mounted) return;
    _timer?.cancel();
    _timer = Timer(
      Duration(seconds: state.content.refreshSeconds),
      () => unawaited(refresh()),
    );
  }

  Future<void> dismiss(AppAnnouncement announcement) async {
    if (!announcement.dismissible) return;
    final next = {...state.dismissed, announcement.dismissKey};
    state = state.copyWith(dismissed: next);
    try {
      await repository.saveDismissed(next);
    } on Object catch (error) {
      AppLogger.debug('Dismissal not saved: $error');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
