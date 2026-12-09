import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/sync_controller.dart'
    show syncCoordinatorProvider;
import 'package:kontaa/services/access/access_guard.dart';

/// How often a signed-in computer asks whether it may still be used. Short,
/// so a pause from the panel lands within minutes; the probe is one row read.
const Duration accessCheckInterval = Duration(minutes: 2);

/// While locked, ask far more often, so pressing Reactivate in the panel
/// unlocks the computer within seconds even if nobody touches it.
const Duration lockedCheckInterval = Duration(seconds: 15);

final accessRepositoryProvider = FutureProvider<AccessRepository>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return AccessRepository(
    client: DioClient(
      config: ref.watch(appConfigProvider),
      timeout: const Duration(seconds: 15),
    ),
    store: SchoolSettingsAccessStore(data.school),
  );
});

final accessGuardProvider =
    StateNotifierProvider<AccessGuardController, AccessBlocks>((ref) {
      // Another school's database has its own blocks.
      ref.watch(workspaceEpochProvider);
      final controller = AccessGuardController(
        () => ref.read(accessRepositoryProvider.future),
        // Unlocked: send up what was recorded while locked, straight away.
        onUnlocked: () async {
          try {
            await ref.read(syncCoordinatorProvider).syncNow(silent: true);
          } on Object catch (error) {
            AppLogger.debug('Sync after unlock failed: $error');
          }
        },
        // Widget tests never reach the network or the database from here.
        enabled: !Platform.environment.containsKey('FLUTTER_TEST'),
      );
      // Check as soon as someone signs in, not two minutes later.
      ref.listen(sessionProvider.select((s) => s.user?.id), (previous, next) {
        if (next != null && next != previous) unawaited(controller.checkNow());
      });
      return controller;
    });

class AccessGuardController extends StateNotifier<AccessBlocks> {
  AccessGuardController(
    this._repository, {
    bool enabled = true,
    this.onUnlocked,
  }) : _enabled = enabled,
       super(AccessBlocks.none) {
    if (enabled) unawaited(_start());
  }

  final Future<AccessRepository> Function() _repository;
  final bool _enabled;
  final Future<void> Function()? onUnlocked;
  Timer? _timer;

  /// The check in flight, shared so "Check again" pressed during a timed
  /// check waits for its answer instead of reporting nothing.
  Future<AccessCheck>? _inFlight;

  /// When the server last answered, for the lock screen.
  DateTime? lastAnswerAt;

  Future<void> _start() async {
    try {
      final repository = await _repository();
      final stored = await repository.stored();
      if (mounted) state = stored;
    } on Object catch (error) {
      AppLogger.debug('Access blocks not read: $error');
    }
    await checkNow();
  }

  /// Asks the server now. Returns what it concluded.
  Future<AccessCheck> checkNow() {
    if (!_enabled || !mounted) return Future.value(AccessCheck.unknown);
    return _inFlight ??= _check().whenComplete(() => _inFlight = null);
  }

  Future<AccessCheck> _check() async {
    final wasLocked = !state.isEmpty;
    try {
      final repository = await _repository();
      final (result, blocks) = await repository.check();
      if (result != AccessCheck.unknown) lastAnswerAt = DateTime.now();
      if (mounted) state = blocks;
      if (result == AccessCheck.blocked) {
        AppLogger.warning('Access blocked by the Kontaa server');
      } else if (wasLocked && blocks.isEmpty) {
        AppLogger.info('Access restored by the Kontaa server');
        final unlocked = onUnlocked;
        if (unlocked != null) unawaited(unlocked());
      }
      return result;
    } on Object catch (error) {
      AppLogger.debug('Access not checked: $error');
      return AccessCheck.unknown;
    } finally {
      _schedule();
    }
  }

  void _schedule() {
    if (!mounted) return;
    _timer?.cancel();
    _timer = Timer(
      state.isEmpty ? accessCheckInterval : lockedCheckInterval,
      () => unawaited(checkNow()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
