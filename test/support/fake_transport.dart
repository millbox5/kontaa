import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/models/sync.dart';

/// A scriptable stand-in for the school server.
///
/// Records every request so tests can assert on ordering and batching, and lets
/// a test choose what the server answers — including failing on demand.
class FakeTransport implements SyncTransport {
  FakeTransport({
    this.serverVersion = '1.0.0',
    this.reachable = true,
    this.healthFailure,
  });

  /// Version the fake server reports.
  final String serverVersion;

  bool reachable;
  String? healthFailure;

  /// Requests the engine has made, in order.
  final List<List<SyncQueueItem>> pushBatches = [];
  final List<({String? since, List<String>? entities})> pullRequests = [];

  /// How the server answers each pushed record.
  PushOutcome Function(SyncQueueItem item)? pushOutcome;

  /// Reason returned with [PushOutcome.rejected].
  String rejectionReason = 'The server refused this record.';

  /// When set, `push` throws this instead of answering.
  AppException? pushFailure;

  /// When set, `pull` throws this instead of answering.
  AppException? pullFailure;

  /// Pages returned by successive `pull` calls, then empty pages.
  final List<PullPage> pullPages = [];

  /// Set to make `pull` always return [repeatedPullPage] (for cursor tests).
  PullPage? repeatedPullPage;

  /// Records the server has stored, keyed `entity:id`.
  final Map<String, Map<String, Object?>> stored = {};

  int _remoteIdSeq = 1000;

  @override
  String describeServer() => 'https://fake.rssms.test';

  @override
  Future<ServerHealth> health() async {
    if (!reachable) {
      return ServerHealth.unreachable(healthFailure ?? 'unreachable');
    }
    return ServerHealth(reachable: true, version: serverVersion);
  }

  @override
  Future<List<PushResult>> push({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    required List<SyncQueueItem> items,
  }) async {
    pushBatches.add(List.of(items));

    final failure = pushFailure;
    if (failure != null) throw failure;

    return [
      for (final item in items)
        () {
          final outcome = pushOutcome?.call(item) ?? PushOutcome.accepted;
          switch (outcome) {
            case PushOutcome.accepted:
              stored['${item.entity}:${item.entityId}'] = item.payload;
              return PushResult(
                entity: item.entity,
                entityId: item.entityId,
                outcome: outcome,
                remoteId: _remoteIdSeq++,
                serverUpdatedAt: DateTime.utc(2026, 5, 1),
              );
            case PushOutcome.rejected:
              return PushResult(
                entity: item.entity,
                entityId: item.entityId,
                outcome: outcome,
                reason: rejectionReason,
              );
            case PushOutcome.conflict:
              return PushResult(
                entity: item.entity,
                entityId: item.entityId,
                outcome: outcome,
                reason: 'A newer version exists on the server.',
                serverUpdatedAt: DateTime.utc(2026, 6, 1),
                remotePayload: {...item.payload, 'name': 'Server version'},
              );
          }
        }(),
    ];
  }

  @override
  Future<PullPage> pull({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    String? since,
    List<String>? entities,
    int limit = 500,
  }) async {
    pullRequests.add((since: since, entities: entities));

    final failure = pullFailure;
    if (failure != null) throw failure;

    final repeated = repeatedPullPage;
    if (repeated != null) return repeated;

    if (pullPages.isEmpty) {
      return PullPage(
        records: const {},
        cursor: since,
        serverVersion: serverVersion,
      );
    }
    return pullPages.removeAt(0);
  }
}

/// Convenience error types for scripting failures.
const networkDown = NetworkException('Could not reach the server.');
const serverBroken = ServerException('Internal server error', 500);
