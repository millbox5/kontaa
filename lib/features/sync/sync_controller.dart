import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import '../../data/local/sync_target.dart';
import '../../data/remote/sync_api.dart';
import '../../data/remote/sync_mock.dart';
import '../../domain/models/sync.dart';
import '../../services/auth/auth_tokens.dart';
import '../../services/profile/profile_uploads.dart';
import '../../services/sync/sync_engine.dart';
import 'data_changes.dart';
import '../auth/sign_in_screen.dart' show cloudAccountRepositoryProvider;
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
      departments: data.departments,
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
      // Lets the server refuse a computer whose session was ended elsewhere.
      headersProvider: () async {
        final id = await data.school.setting(AuthStorageKeys.sessionId);
        return id == null || id.isEmpty ? const {} : {'X-Kontaa-Session': id};
      },
    ),
    config: config,
  );
});

/// Detailed health information for the Sync Health screen.
///
/// Renders from SQLite plus the reachability already learned from real sync
/// traffic — it never blocks on the network. The screen offers an explicit
/// "Check connection" action via `SyncCoordinator.checkServer`.
final syncHealthDetailProvider = FutureProvider<SyncHealth>((ref) async {
  final engine = await ref.watch(syncEngineProvider.future);
  return engine.health(server: engine.lastServerHealth);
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

  /// Marker the server puts on a refusal when this device's session ended
  /// (the account signed in elsewhere, or an administrator signed it out).
  static const endedSessionMarker = 'SESSION_ENDED: ';

  /// Signs this computer out when the server says its session has ended.
  /// Unsynced work stays in the outbox and goes up after the next sign-in.
  Future<void> _handleEndedSession(String? error) async {
    if (error == null || !error.contains(endedSessionMarker)) return;
    final reason = error.substring(
      error.indexOf(endedSessionMarker) + endedSessionMarker.length,
    );
    try {
      final data = await _ref.read(appDataProvider.future);
      for (final key in [
        AuthStorageKeys.sessionId,
        AuthStorageKeys.token,
        AuthStorageKeys.userId,
        AuthStorageKeys.schoolId,
      ]) {
        await data.school.removeSetting(key);
      }
    } on Object catch (e) {
      AppLogger.warning('Could not clear the ended session: $e');
    }
    _ref.read(signedOutNoticeProvider.notifier).state = reason.trim();
    _ref.read(sessionProvider.notifier).signOut();
  }

  final Ref _ref;
  Timer? _periodicTimer;
  Timer? _debounceTimer;
  bool _isDisposed = false;
  bool _inFlight = false;

  /// Whether a manual or automatic sync is mid-run. The UI stays usable
  /// regardless — this only drives the spinner.
  bool get isSyncing => _inFlight;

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
      _ref
          .read(syncHealthProvider.notifier)
          .record(pendingCount: counts.unsynced);
    } catch (_) {
      // Ignored during early boot or teardown.
    }
  }

  /// Keeps the signed-in session pointing at the account's canonical row.
  ///
  /// A pull can move the local user onto the server id when the same username
  /// already existed, or change their role. Without this the session keeps a
  /// retired id, and every id-keyed list (approvals, notifications, "my
  /// requests") silently misses the person's own work.
  Future<void> _refreshSessionUser() async {
    final signedIn = _ref.read(sessionProvider).user;
    if (signedIn == null) return;
    try {
      final data = await _ref.read(appDataProvider.future);
      final user =
          await data.users.findByUsername(signedIn.username) ??
          await data.users.findByEmail(signedIn.email) ??
          await data.users.findById(signedIn.id);
      if (user == null) return;
      final role = await data.roles.findById(user.roleId);
      _ref.read(sessionProvider.notifier).refreshIdentity(user, role: role);
    } on Object catch (error) {
      AppLogger.debug('Could not refresh the signed-in account: $error');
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
  ///
  /// [redownload] first rewinds the pull cursor, so every record the school
  /// has on the server is fetched again. It repairs a device that is missing
  /// data.
  Future<SyncRunResult> syncNow({
    bool silent = false,
    bool redownload = false,
  }) async {
    final shellNotifier = _ref.read(syncHealthProvider.notifier);

    try {
      final engine = await _ref.read(syncEngineProvider.future);
      if (engine.isRunning) {
        return const SyncRunResult.skipped('Sync already in progress.');
      }

      _inFlight = true;
      shellNotifier.record(status: SyncHealthStatus.inFlight);

      final SyncRunResult result;
      try {
        result = redownload
            ? await engine.redownloadEverything()
            : await engine.run();
      } finally {
        _inFlight = false;
      }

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

      await _handleEndedSession(result.error);
      if (result.pulled > 0) await _refreshSessionUser();

      // A signature or letterhead saved while offline goes up now.
      if (result.error == null) {
        unawaited(() async {
          try {
            final accounts = await _ref.read(
              cloudAccountRepositoryProvider.future,
            );
            await ProfileUploads.flush(data, accounts);
          } on Object catch (error) {
            AppLogger.debug('Profile uploads skipped: $error');
          }
        }());
      }

      // Remote rows landed: invalidate health details and open conflicts,
      // and fan out a refresh to every screen watching dataVersionProvider.
      _ref.invalidate(syncHealthDetailProvider);
      _ref.invalidate(openConflictsProvider);
      if (result.pulled > 0) {
        _ref.read(dataVersionProvider.notifier).state++;
      }

      return result;
    } catch (e, stack) {
      _inFlight = false;
      AppLogger.error(
        'Sync failed in coordinator',
        error: e,
        stackTrace: stack,
      );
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

  /// Downloads and applies remote changes without pushing first.
  ///
  /// Used by the realtime layer and immediately after sign-in so a returning
  /// user sees their cloud data within seconds. Silently does nothing when a
  /// full sync already holds the engine gate — the periodic timer retries.
  Future<SyncRunResult> pullNow({bool silent = true}) async {
    try {
      final engine = await _ref.read(syncEngineProvider.future);
      final pulled = await engine.pullNow();
      if (pulled > 0) {
        await _refreshSessionUser();
        _ref.read(dataVersionProvider.notifier).state++;
        _ref.invalidate(syncHealthDetailProvider);
        _ref.invalidate(openConflictsProvider);
        await _refreshPendingCount();
      }
      return SyncRunResult(
        pushed: 0,
        pulled: pulled,
        failed: 0,
        conflicts: 0,
        duration: Duration.zero,
      );
    } catch (e, stack) {
      AppLogger.error(
        'Pull failed in coordinator',
        error: e,
        stackTrace: stack,
      );
      return SyncRunResult.skipped(e.toString());
    }
  }

  /// One explicit server check for the Sync Health screen's button.
  Future<ServerHealth> checkServer() async {
    try {
      final engine = await _ref.read(syncEngineProvider.future);
      return await engine.checkServer();
    } catch (e, stack) {
      AppLogger.error('Server check failed', error: e, stackTrace: stack);
      return ServerHealth.unreachable(e.toString());
    } finally {
      _ref.invalidate(syncHealthDetailProvider);
    }
  }

  /// Resolves a conflict and triggers sync.
  Future<void> resolveConflict(
    SyncConflict conflict, {
    required bool keepLocal,
  }) async {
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
