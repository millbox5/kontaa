import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import '../../data/local/sync_target.dart';
import '../../data/remote/sync_api.dart';
import '../../data/remote/sync_mock.dart';
import '../../domain/models/sync.dart';
import '../../services/auth/auth_tokens.dart';
import '../../services/sync/sync_engine.dart';
import '../shell/providers/shell_providers.dart' hide SyncHealth;

/// Builds a sync engine bound to this installation's database and server.
final syncEngineProvider = FutureProvider<SyncEngine>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return SyncEngine(
    outbox: data.outbox,
    syncDao: data.sync,
    school: data.school,
    targets: SyncTargetRegistry.fromDaos(
      categories: data.categories,
      stores: data.stores,
      items: data.items,
      suppliers: data.suppliers,
      movements: data.movements,
      requisitions: data.requisitions,
      stockTakes: data.stockTakes,
      roles: data.roles,
      users: data.users,
    ),
    transport: await ref.read(_syncTransportProvider.future),
  );
});

final _syncTransportProvider = FutureProvider<SyncTransport>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  final config = ref.watch(appConfigProvider);
  try {
    final mock = await data.school.setting('sync.mock');
    final flag = mock?.toLowerCase() ?? '';
    if (flag == '1' || flag == 'true' || flag == 'yes') {
      return const MockSyncTransport();
    }
  } on Object {
    // If reading settings fails at startup, fall through to the real transport.
  }
  return SyncApi(
    client: DioClient(
      config: config,
      timeout: const Duration(seconds: 10),
      tokenProvider: () => data.school.setting(AuthStorageKeys.token),
    ),
    config: config,
  );
});

/// Detailed health information for the Sync Health screen.
final syncHealthDetailProvider = FutureProvider<SyncHealth>((ref) async {
  final engine = await ref.watch(syncEngineProvider.future);
  return engine.health();
});

/// Currently open unresolved conflicts.
final openConflictsProvider = FutureProvider<List<SyncConflict>>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return data.sync.openConflicts();
});

/// Central coordinator managing background and manual sync across the app.
final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final coordinator = SyncCoordinator(ref);
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

class SyncCoordinator {
  SyncCoordinator(this._ref) {
    _startPeriodicSync();
    _refreshPendingCount();
  }

  final Ref _ref;
  Timer? _periodicTimer;
  Timer? _debounceTimer;
  bool _isDisposed = false;

  void dispose() {
    _isDisposed = true;
    _periodicTimer?.cancel();
    _debounceTimer?.cancel();
  }

  /// Refreshes the outbox pending count into the shell status bar immediately.
  Future<void> _refreshPendingCount() async {
    try {
      final data = await _ref.read(appDataProvider.future);
      final counts = await data.outbox.counts();
      if (_isDisposed) return;
      _ref.read(syncHealthProvider.notifier).record(
            pendingCount: counts.unsynced,
          );
    } catch (_) {
      // Ignored during early boot or teardown.
    }
  }

  /// Starts a periodic silent sync every 90 seconds.
  void _startPeriodicSync() {
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(const Duration(seconds: 90), (_) {
      if (!_isDisposed) {
        syncNow(silent: true);
      }
    });
  }

  /// Automatically triggers a debounced sync in the background after local data entry.
  void triggerAutoSync() {
    // Immediately reflect new pending item in the UI badge
    _refreshPendingCount();

    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 2), () {
      if (!_isDisposed) {
        syncNow(silent: true);
      }
    });
  }

  /// Runs a synchronisation run.
  ///
  /// Updates both shell health notifier and detail health provider.
  Future<SyncRunResult> syncNow({bool silent = false}) async {
    final shellNotifier = _ref.read(syncHealthProvider.notifier);

    try {
      final engine = await _ref.read(syncEngineProvider.future);
      if (engine.isRunning) {
        return const SyncRunResult.skipped('Sync already in progress.');
      }

      shellNotifier.record(status: SyncHealthStatus.inFlight);

      final result = await engine.run();

      final data = await _ref.read(appDataProvider.future);
      final counts = await data.outbox.counts();

      final status = result.error != null
          ? SyncHealthStatus.failed
          : SyncHealthStatus.ok;

      shellNotifier.record(
        lastRunAt: DateTime.now(),
        status: status,
        pendingCount: counts.unsynced,
        lastError: result.error,
      );

      // Invalidate health details and open conflicts so screens update live
      _ref.invalidate(syncHealthDetailProvider);
      _ref.invalidate(openConflictsProvider);

      return result;
    } catch (e, stack) {
      AppLogger.error('Sync failed in coordinator', error: e, stackTrace: stack);
      shellNotifier.record(
        lastRunAt: DateTime.now(),
        status: SyncHealthStatus.failed,
        lastError: e.toString(),
      );
      _ref.invalidate(syncHealthDetailProvider);
      return SyncRunResult(
        pushed: 0,
        pulled: 0,
        failed: 0,
        conflicts: 0,
        duration: Duration.zero,
        error: e.toString(),
      );
    }
  }

  /// Resolves a conflict and triggers sync.
  Future<void> resolveConflict(SyncConflict conflict, {required bool keepLocal}) async {
    final engine = await _ref.read(syncEngineProvider.future);
    await engine.resolveConflict(conflict, keepLocal: keepLocal);
    _ref.invalidate(openConflictsProvider);
    _ref.invalidate(syncHealthDetailProvider);
    await syncNow(silent: true);
  }

  /// Retries all failed items.
  Future<int> retryAllFailed() async {
    final engine = await _ref.read(syncEngineProvider.future);
    final count = await engine.retryFailed();
    _ref.invalidate(syncHealthDetailProvider);
    await syncNow(silent: true);
    return count;
  }

  /// Discards one failed change.
  Future<void> discardChange(String entity, String entityId) async {
    final engine = await _ref.read(syncEngineProvider.future);
    await engine.discardChange(entity, entityId);
    _ref.invalidate(syncHealthDetailProvider);
    _refreshPendingCount();
  }
}
