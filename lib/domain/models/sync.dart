import 'model_utils.dart';
import '../enums.dart';

/// What happened to a record while it was waiting to be pushed.
enum SyncOperation {
  create('create', 'Create'),
  update('update', 'Update'),
  delete('delete', 'Delete');

  const SyncOperation(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static SyncOperation fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => update);
}

/// One row of the outbox: "this local record still has to reach the server".
class SyncQueueItem {
  const SyncQueueItem({
    required this.id,
    required this.entity,
    required this.entityId,
    required this.operation,
    required this.payload,
    required this.queuedAt,
    this.state = SyncState.pending,
    this.attempts = 0,
    this.lastAttemptAt,
    this.lastError,
    this.priority = 5,
    this.nextRetryAt,
  });

  final String id;

  /// Table name, e.g. `stock_movements`.
  final String entity;
  final String entityId;
  final SyncOperation operation;
  final Map<String, Object?> payload;
  final DateTime queuedAt;
  final SyncState state;
  final int attempts;
  final DateTime? lastAttemptAt;
  final String? lastError;

  /// Lower runs first. Movements outrank master data so stock is never stale
  /// at the server because an item row failed to upload.
  final int priority;

  factory SyncQueueItem.fromMap(Map<String, Object?> map) => SyncQueueItem(
    id: readString(map, 'id'),
    entity: readString(map, 'entity'),
    entityId: readString(map, 'entity_id'),
    operation: SyncOperation.fromStorage(readString(map, 'operation')),
    payload: readMap(map, 'payload'),
    queuedAt: readDateTime(map, 'queued_at'),
    state: SyncState.fromStorage(readString(map, 'state')),
    attempts: readInt(map, 'attempts'),
    lastAttemptAt: readDateTimeOrNull(map, 'last_attempt_at'),
    lastError: readStringOrNull(map, 'last_error'),
    priority: readInt(map, 'priority', fallback: 5),
    nextRetryAt: readDateTimeOrNull(map, 'next_retry_at'),
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'entity': entity,
    'entity_id': entityId,
    'operation': operation.storageKey,
    'payload': encodeJson(payload),
    'queued_at': encodeDateTime(queuedAt),
    'state': state.storageKey,
    'attempts': attempts,
    'last_attempt_at': encodeDateTimeOrNull(lastAttemptAt),
    'last_error': lastError,
    'priority': priority,
    'next_retry_at': encodeDateTimeOrNull(nextRetryAt),
  };

  /// When a backed-off retry becomes eligible, null meaning "right now".
  final DateTime? nextRetryAt;

  bool get isDueNow =>
      nextRetryAt == null || !nextRetryAt!.isAfter(DateTime.now().toUtc());

  /// Backoff schedule: 1s, 5s, 30s, 2min, 10min, then give up.
  static const List<int> backoffSeconds = [1, 5, 30, 120, 600];

  static const int maxAttempts = 5;

  bool get isExhausted => attempts >= maxAttempts;

  Duration get nextRetryDelay => Duration(
    seconds: backoffSeconds[attempts.clamp(0, backoffSeconds.length - 1)],
  );

  SyncQueueItem copyWith({
    SyncState? state,
    int? attempts,
    DateTime? lastAttemptAt,
    String? lastError,
    Map<String, Object?>? payload,
  }) => SyncQueueItem(
    id: id,
    entity: entity,
    entityId: entityId,
    operation: operation,
    payload: payload ?? this.payload,
    queuedAt: queuedAt,
    state: state ?? this.state,
    attempts: attempts ?? this.attempts,
    lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
    lastError: lastError,
    priority: priority,
  );
}

/// A record the server rejected because its copy is newer.
class SyncConflict {
  const SyncConflict({
    required this.entity,
    required this.entityId,
    required this.localUpdatedAt,
    required this.remoteUpdatedAt,
    required this.localPayload,
    required this.remotePayload,
    this.resolvedAt,
    this.resolution,
  });

  final String entity;
  final String entityId;
  final DateTime localUpdatedAt;
  final DateTime remoteUpdatedAt;
  final Map<String, Object?> localPayload;
  final Map<String, Object?> remotePayload;
  final DateTime? resolvedAt;

  /// `local`, `remote` or `merged`.
  final String? resolution;

  bool get isResolved => resolvedAt != null;

  /// The side with the newer timestamp wins by default ("last write wins").
  bool get remoteWins => remoteUpdatedAt.isAfter(localUpdatedAt);

  SyncConflict resolve(String resolution) => SyncConflict(
    entity: entity,
    entityId: entityId,
    localUpdatedAt: localUpdatedAt,
    remoteUpdatedAt: remoteUpdatedAt,
    localPayload: localPayload,
    remotePayload: remotePayload,
    resolvedAt: DateTime.now(),
    resolution: resolution,
  );
}

/// Snapshot shown on the Sync Health screen.
class SyncHealth {
  const SyncHealth({
    required this.state,
    required this.pendingCount,
    required this.failedCount,
    required this.conflictCount,
    required this.syncedCount,
    this.lastSuccessAt,
    this.lastAttemptAt,
    this.isOnline = false,
    this.isRunning = false,
    this.serverUrl = '',
    this.serverVersion,
    this.message = '',
    this.failures = const [],
  });

  const SyncHealth.unknown()
    : state = SyncState.pending,
      pendingCount = 0,
      failedCount = 0,
      conflictCount = 0,
      syncedCount = 0,
      lastSuccessAt = null,
      lastAttemptAt = null,
      isOnline = false,
      isRunning = false,
      serverUrl = '',
      serverVersion = null,
      message = 'Not checked yet.',
      failures = const [];

  final SyncState state;
  final int pendingCount;
  final int failedCount;
  final int conflictCount;
  final int syncedCount;
  final DateTime? lastSuccessAt;
  final DateTime? lastAttemptAt;
  final bool isOnline;
  final bool isRunning;
  final String serverUrl;
  final String? serverVersion;
  final String message;

  /// The most recent per-item errors, for the expandable details panel.
  final List<SyncQueueItem> failures;

  int get unsyncedCount => pendingCount + failedCount + conflictCount;

  bool get isHealthy =>
      isOnline && failedCount == 0 && conflictCount == 0 && pendingCount == 0;

  /// Green / amber / red indicator on the health screen.
  String get indicator {
    if (!isOnline) return 'offline';
    if (failedCount > 0 || conflictCount > 0) return 'degraded';
    if (pendingCount > 0) return 'busy';
    return 'healthy';
  }
}

/// Result of one synchronisation run.
class SyncRunResult {
  const SyncRunResult({
    required this.pushed,
    required this.pulled,
    required this.failed,
    required this.conflicts,
    required this.duration,
    this.error,
  });

  const SyncRunResult.skipped(String reason)
    : pushed = 0,
      pulled = 0,
      failed = 0,
      conflicts = 0,
      duration = Duration.zero,
      error = reason;

  final int pushed;
  final int pulled;
  final int failed;
  final int conflicts;
  final Duration duration;
  final String? error;

  bool get isSuccess => error == null && failed == 0 && conflicts == 0;

  @override
  String toString() => error != null
      ? 'SyncRunResult(error: $error)'
      : 'SyncRunResult(pushed: $pushed, pulled: $pulled, failed: $failed, '
            'conflicts: $conflicts, in ${duration.inMilliseconds}ms)';
}
