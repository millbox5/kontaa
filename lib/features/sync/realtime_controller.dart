import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import '../../core/session/session.dart';
import '../../data/local/app_data.dart';
import '../../data/local/sync_target.dart';
import '../../data/remote/pocketbase_realtime.dart';
import '../../data/remote/realtime_transport.dart';
import '../../services/auth/auth_tokens.dart';
import '../shell/providers/shell_providers.dart';
import 'sync_controller.dart';

/// The connection used to learn about remote changes.
///
/// A noop transport is returned whenever realtime cannot work: a mocked sync
/// installation, or a web build. Everything downstream has one code path.
final realtimeTransportProvider = FutureProvider<RealtimeTransport>((
  ref,
) async {
  if (kIsWeb) return const NoopRealtimeTransport();

  final data = await ref.watch(appDataProvider.future);
  try {
    final mock = await data.school.setting('sync.mock');
    final flag = mock?.toLowerCase() ?? '';
    if (flag == '1' || flag == 'true' || flag == 'yes') {
      return const NoopRealtimeTransport();
    }
  } on Object {
    // A settings read failure is not a reason to disable realtime.
  }

  final client = DioClient(
    config: ref.watch(appConfigProvider),
    timeout: const Duration(seconds: 10),
    tokenProvider: () => data.school.setting(AuthStorageKeys.token),
  );
  return PocketBaseRealtime(client: client);
});

/// Live status of the realtime connection, for the dashboard chip.
final realtimeStatusProvider = StateProvider<RealtimeStatus>(
  (ref) => RealtimeStatus.idle,
);

/// Whether this school wants realtime updates (default: yes).
///
/// `sync.realtime` set to `0`, `false` or `no` turns the stream off; the
/// periodic sync keeps running, so data still arrives — only the delay grows.
final realtimeEnabledProvider = FutureProvider<bool>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  try {
    final raw =
        (await data.school.setting('sync.realtime'))?.toLowerCase() ?? '';
    return !(raw == '0' || raw == 'false' || raw == 'no');
  } on Object {
    return true;
  }
});

final realtimeCoordinatorProvider = Provider<RealtimeCoordinator>((ref) {
  final coordinator = RealtimeCoordinator(ref);
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

/// Turns a burst of server change notifications into one download.
///
/// Events arrive per record; a bulk edit on the server can produce hundreds.
/// Applying them individually would re-read the database constantly, so events
/// only trigger a pull through the normal ordered-sync path: a quiet window
/// coalesces the burst, and a deadline stops a steady stream from starving the
/// refresh forever. A failed pull is ignored — the periodic sync is the
/// permanent safety net and is never suppressed.
class RealtimeCoordinator {
  RealtimeCoordinator(this._ref) {
    _sessionListener = _ref.listen(sessionProvider, (previous, next) {
      if (next.isSignedIn && !(previous?.isSignedIn ?? false)) {
        unawaited(start());
      } else if (!next.isSignedIn && (previous?.isSignedIn ?? false)) {
        unawaited(stop());
      }
    });
  }

  static const Duration _quietWindow = Duration(milliseconds: 1200);
  static const Duration _maxLatency = Duration(seconds: 8);

  final Ref _ref;
  StreamSubscription<RealtimeEvent>? _eventSubscription;
  StreamSubscription<RealtimeStatus>? _statusSubscription;
  ProviderSubscription<Session>? _sessionListener;
  Timer? _quietTimer;
  Timer? _deadlineTimer;
  RealtimeTransport? _transport;
  bool _pending = false;
  bool _started = false;
  bool _isDisposed = false;

  /// True once the stream is connected and subscribed.
  bool get isLive => (_transport?.status ?? RealtimeStatus.idle).isLive;

  /// Connects if the gates allow it. Safe to call repeatedly: sign-in, boot and
  /// a token refresh all have a reason to ask for a live subscription.
  Future<void> start() async {
    if (_isDisposed) return;
    try {
      final enabled = await _ref.read(realtimeEnabledProvider.future);
      if (!enabled) {
        AppLogger.debug('Realtime disabled by school setting');
        return;
      }
      final data = await _ref.read(appDataProvider.future);
      final token = await data.school.setting(AuthStorageKeys.token);
      if (token == null || token.isEmpty) {
        // No cloud session: nothing to subscribe with. The local app keeps
        // working and the periodic sync picks this up after a sign-in.
        return;
      }

      final transport = await _ref.read(realtimeTransportProvider.future);
      if (transport is NoopRealtimeTransport) return;

      if (_transport != transport) {
        await _detach();
        _transport = transport;
        _eventSubscription = transport.events.listen(
          _onEvent,
          onError: (Object error) {
            AppLogger.warning('Realtime event stream failed: $error');
          },
        );
        _statusSubscription = transport.statusChanges.listen(_onStatus);
      }

      await transport.start(topics: _topics(data), authToken: token);
      _started = true;
    } catch (e, stack) {
      AppLogger.warning('Realtime could not start: $e', stackTrace: stack);
    }
  }

  /// Collection-level topics, derived from the pull contract so a new synced
  /// entity needs no edit here. Record ids are never trusted from an event: the
  /// server's access rules decide what this installation may see.
  List<String> _topics(AppData data) => SyncTargetRegistry.fromDaos(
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
  ).pullEntities;

  Future<void> stop() async {
    _started = false;
    _cancelTimers();
    final transport = _transport;
    _transport = null;
    await _detach();
    if (transport != null) {
      try {
        await transport.stop();
      } catch (e) {
        AppLogger.debug('Realtime stop failed: $e');
      }
    }
    if (!_isDisposed) {
      _ref.read(realtimeStatusProvider.notifier).state = RealtimeStatus.idle;
    }
  }

  Future<void> _detach() async {
    await _eventSubscription?.cancel();
    await _statusSubscription?.cancel();
    _eventSubscription = null;
    _statusSubscription = null;
  }

  void _onStatus(RealtimeStatus status) {
    if (_isDisposed) return;
    _ref.read(realtimeStatusProvider.notifier).state = status;
    if (status == RealtimeStatus.connected && _pending) {
      _flush();
    }
  }

  void _onEvent(RealtimeEvent event) {
    if (_isDisposed) return;
    _pending = true;
    _quietTimer?.cancel();
    _quietTimer = Timer(_quietWindow, _flush);
    _deadlineTimer ??= Timer(_maxLatency, _flush);
  }

  void _flush() {
    if (!_pending || _isDisposed) return;
    _pending = false;
    _cancelTimers();
    unawaited(_ref.read(syncCoordinatorProvider).pullNow(silent: true));
  }

  void _cancelTimers() {
    _quietTimer?.cancel();
    _quietTimer = null;
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
  }

  void dispose() {
    _isDisposed = true;
    _cancelTimers();
    unawaited(_detach());
    final transport = _transport;
    _transport = null;
    if (transport != null) {
      unawaited(transport.dispose());
    }
    _sessionListener?.close();
    _sessionListener = null;
  }

  /// Whether start() has already run for this session.
  bool get isStarted => _started;
}
