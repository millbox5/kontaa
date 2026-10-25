// Simple mock transport that never contacts the network and always reports
// the server as healthy. Useful for a "ready-to-go" demo build where the
// cloud backend is not needed.
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/models/sync.dart';

class MockSyncTransport implements SyncTransport {
  const MockSyncTransport();

  @override
  String describeServer() => 'mock://local';

  @override
  Future<ServerHealth> health() async {
    return const ServerHealth(
      reachable: true,
      version: 'mock',
      message: 'Mock sync transport (no network)',
    );
  }

  @override
  Future<List<PushResult>> push({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    required List<SyncQueueItem> items,
  }) async {
    final results = <PushResult>[];
    for (final item in items) {
      results.add(
        PushResult(
          entity: item.entity,
          entityId: item.entityId,
          outcome: PushOutcome.accepted,
          remoteId: null,
          serverUpdatedAt: item.queuedAt.add(const Duration(seconds: 1)),
          reason: '',
        ),
      );
    }
    return results;
  }

  @override
  Future<PullPage> pull({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    String? since,
    List<String>? entities,
    int limit = AppConstants.syncPullPageSize,
  }) async {
    return const PullPage.empty();
  }
}
