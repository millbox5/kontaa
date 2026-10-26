import '../../core/config/constants.dart';
import '../local/local_database.dart';
import '../../core/config/env.dart';
import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';
import '../../domain/models/sync.dart';
import '../../services/licence/licence_service.dart';

/// What the server decided about one pushed record.
enum PushOutcome {
  accepted('accepted'),
  conflict('conflict'),
  rejected('rejected');

  const PushOutcome(this.wireName);

  final String wireName;

  static PushOutcome? tryParse(String? value) {
    for (final outcome in values) {
      if (outcome.wireName == value) return outcome;
    }
    return null;
  }
}

/// The server's verdict on a single record.
class PushResult {
  const PushResult({
    required this.entity,
    required this.entityId,
    required this.outcome,
    this.remoteId,
    this.serverUpdatedAt,
    this.reason,
    this.remotePayload,
  });

  final String entity;
  final String entityId;
  final PushOutcome outcome;
  final int? remoteId;
  final DateTime? serverUpdatedAt;

  /// Why a record was rejected, shown on the Sync Health screen.
  final String? reason;

  /// The server's copy, present when the outcome is a conflict.
  final Map<String, Object?>? remotePayload;

  factory PushResult.fromJson(Map<String, Object?> json) => PushResult(
    entity: _string(json['entity']),
    entityId: _string(json['id']),
    outcome:
        PushOutcome.tryParse(json['status'] as String?) ?? PushOutcome.rejected,
    remoteId: json['remoteId'] is num
        ? (json['remoteId']! as num).toInt()
        : null,
    serverUpdatedAt: _date(json['serverUpdatedAt']),
    reason: json['reason'] as String?,
    remotePayload: json['payload'] is Map
        ? (json['payload']! as Map).map((k, v) => MapEntry(k.toString(), v))
        : null,
  );

  static String _string(Object? value) => value?.toString() ?? '';

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}

/// One page of changes from the server.
class PullPage {
  const PullPage({
    required this.records,
    required this.cursor,
    this.serverVersion,
    this.hasMore = false,
  });

  const PullPage.empty()
    : records = const {},
      cursor = null,
      serverVersion = null,
      hasMore = false;

  /// Entity name -> rows.
  final Map<String, List<Map<String, Object?>>> records;

  /// Echo this back on the next pull. PocketBase uses an opaque
  /// `<updated>|<record-id>` cursor so records written in the same
  /// millisecond cannot be skipped.
  final String? cursor;
  final String? serverVersion;
  final bool hasMore;

  int get totalRecords =>
      records.values.fold(0, (sum, rows) => sum + rows.length);

  factory PullPage.fromJson(Map<String, Object?> json) {
    final raw = json['records'];
    final records = <String, List<Map<String, Object?>>>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final rows = entry.value;
        if (rows is List) {
          records[entry.key.toString()] = [
            for (final row in rows)
              if (row is Map) row.map((k, v) => MapEntry(k.toString(), v)),
          ];
        }
      }
    }
    return PullPage(
      records: records,
      cursor: json['cursor'] is String ? json['cursor']! as String : null,
      serverVersion: json['serverVersion'] as String?,
      hasMore: json['hasMore'] == true,
    );
  }
}

/// Server presence and version.
class ServerHealth {
  const ServerHealth({
    required this.reachable,
    this.version,
    this.serverTime,
    this.message = '',
    this.checked = true,
    this.sessionExpired = false,
  });

  const ServerHealth.unreachable(String reason)
    : reachable = false,
      version = null,
      serverTime = null,
      message = reason,
      checked = true,
      sessionExpired = false;

  /// The server answered, but refused the cached sign-in.
  ///
  /// Kept apart from [unreachable] because it is not a connection problem:
  /// retrying cannot fix it, and calling it "offline" hides the one action
  /// that can — signing in again.
  const ServerHealth.sessionExpired()
    : reachable = true,
      version = null,
      serverTime = null,
      message =
          'The server no longer accepts this sign-in. Sign in again to '
          'resume syncing.',
      checked = true,
      sessionExpired = true;

  /// The server refused because this installation never signed in to it.
  ///
  /// A local password is enough to use the app; it is not enough to sync.
  const ServerHealth.notSignedIn()
    : reachable = true,
      version = null,
      serverTime = null,
      message =
          'This device is signed in locally, but not to the school server. '
          'Sign in with the school account to sync.',
      checked = true,
      sessionExpired = true;

  /// The server has not been contacted yet. Distinct from [unreachable] so
  /// the health screen never claims "offline" before the first check lands.
  const ServerHealth.unknown()
    : reachable = false,
      version = null,
      serverTime = null,
      message = 'Not checked yet',
      checked = false,
      sessionExpired = false;

  final bool reachable;
  final String? version;
  final DateTime? serverTime;
  final String message;

  /// False until something — a sync, a probe, an explicit check — has
  /// actually reached the server.
  final bool checked;

  /// True when the server rejected the bearer token, which only a fresh
  /// sign-in can repair.
  final bool sessionExpired;
}

/// The part of the server the sync engine depends on.
///
/// An interface rather than a concrete class so the engine can be tested
/// against a fake without a network stack — sync correctness is exactly the
/// code that most needs testing.
abstract class SyncTransport {
  /// Whether the server is reachable, and which version it runs.
  Future<ServerHealth> health();

  /// Uploads a batch of queued changes.
  Future<List<PushResult>> push({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    required List<SyncQueueItem> items,
  });

  /// Downloads everything changed since [since].
  Future<PullPage> pull({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    String? since,
    List<String>? entities,
    int limit,
  });

  /// Server address shown on the Sync Health screen.
  String describeServer();
}

/// The sync and licence HTTP surface, in one place.
///
/// Everything the app sends to the school server goes through this class, so
/// the wire format has exactly one implementation to keep correct.
class SyncApi implements SyncTransport {
  SyncApi({required this.client, AppConfig? config})
    : _config = config ?? const AppConfig();

  /// The configured HTTP client. Public so a caller can add interceptors.
  final DioClient client;
  final AppConfig _config;

  Environment get environment => _config.environment;

  @override
  String describeServer() => _config.apiBaseUrl;

  @override
  Future<ServerHealth> health() async {
    try {
      final json = await client.getJson(_config.environment.healthPath);
      return ServerHealth(
        reachable: true,
        version: json['version'] as String?,
        serverTime: json['time'] is String
            ? DateTime.tryParse(json['time']! as String)
            : null,
      );
    } on NetworkException catch (error) {
      return ServerHealth.unreachable(error.message);
    } on ServerException catch (error) {
      // The server answered but is unhappy: still reachable, not usable.
      return ServerHealth.unreachable(error.message);
    }
  }

  @override
  Future<List<PushResult>> push({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    required List<SyncQueueItem> items,
  }) async {
    if (items.isEmpty) return const [];

    final response = await client.postJson(_config.environment.syncPushPath, {
      'installId': installId,
      'machineId': machineId,
      'deviceLabel': deviceLabel,
      'schoolCode': schoolCode,
      'protocolVersion': AppConstants.syncProtocolVersion,
      'appVersion': AppConstants.appVersion,
      'records': [
        for (final item in items)
          {
            'entity': item.entity,
            'id': item.entityId,
            'operation': item.operation.storageKey,
            'queuedAt': item.queuedAt.toUtc().toIso8601String(),
            'payload': item.payload,
          },
      ],
    });

    final results = response['results'];
    if (results is! List) {
      throw const ServerException(
        'The server accepted the sync but returned no results, so nothing was '
        'marked as delivered.',
      );
    }

    return [
      for (final row in results)
        if (row is Map)
          PushResult.fromJson(row.map((k, v) => MapEntry(k.toString(), v))),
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
    int limit = AppConstants.syncPullPageSize,
  }) async {
    final json = await client.getJson(
      _config.environment.syncPullPath,
      query: {
        'installId': installId,
        'machineId': machineId,
        'deviceLabel': deviceLabel,
        'schoolCode': schoolCode,
        'appVersion': AppConstants.appVersion,
        // Tells the server which row shapes this build can store.
        'schema': LocalDatabase.schemaVersion,
        'limit': limit,
        if (since != null && since.isNotEmpty) 'since': since,
        if (entities != null && entities.isNotEmpty)
          'entities': entities.join(','),
      },
    );
    return PullPage.fromJson(json);
  }
}

/// [SyncApi] adapted to the licence validation contract.
///
/// Lives here rather than on `SyncApi` itself so the licence layer never has to
/// know about sync entities.
class RemoteLicenceValidationClient implements LicenceValidationClient {
  RemoteLicenceValidationClient({required this.client, AppConfig? config})
    : _config = config ?? const AppConfig();

  final DioClient client;
  final AppConfig _config;

  @override
  Future<LicenceValidationResponse> validate({
    required String licenceKey,
    required String schoolCode,
    required String installId,
    required String machineId,
    required String appVersion,
  }) async {
    try {
      final json = await client
          .postJson(_config.environment.licenceValidatePath, {
            'licenceKey': licenceKey,
            'schoolCode': schoolCode,
            'installId': installId,
            'machineId': machineId,
            'appVersion': appVersion,
          });

      return LicenceValidationResponse(
        reachable: true,
        accepted:
            json['accepted'] == true ||
            json['status'] == 'active' ||
            json['status'] == 'in_grace',
        nonce: json['nonce'] as String?,
        graceDays: json['graceDays'] is num
            ? (json['graceDays']! as num).toInt()
            : null,
        message: (json['message'] as String?) ?? '',
        serverVersion: json['serverVersion'] as String?,
      );
    } on NetworkException catch (error) {
      return LicenceValidationResponse.unreachable(error.message);
    } on ServerException catch (error) {
      // A 404/405 is not a judgement about the key: this backend has no
      // licence route at all. Report it as unreachable so the offline path and
      // its grace period keep the school working.
      final code = error.code;
      if (code == 404 || code == 405) {
        return LicenceValidationResponse.unreachable(
          'This server has no licence validation endpoint ($code).',
        );
      }
      // A 4xx here is a genuine refusal: the key was revoked, or it is already
      // activated on another machine.
      return LicenceValidationResponse(
        reachable: true,
        accepted: false,
        message: error.message,
      );
    }
  }
}
