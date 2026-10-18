import '../enums.dart';

/// Common shape of every record that participates in synchronisation.
///
/// Identifiers are client-generated UUID strings so a record created offline
/// can be pushed later without a round trip. [remoteId] is filled in once the
/// server has accepted the row, and [updatedAt] drives last-write-wins
/// conflict detection.
abstract class SyncableEntity {
  const SyncableEntity({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.syncState = SyncState.pending,
    this.remoteId,
  });

  final String id;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Soft-delete marker. Deleted rows are kept so the deletion can be synced.
  final DateTime? deletedAt;

  final SyncState syncState;
  final int? remoteId;

  bool get isDeleted => deletedAt != null;

  bool get needsSync =>
      syncState == SyncState.pending ||
      syncState == SyncState.failed ||
      syncState == SyncState.conflict;

  /// The shared columns, merged into each entity's own `toMap()`.
  Map<String, Object?> baseToMap() => {
        'id': id,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        'deleted_at': deletedAt?.toUtc().toIso8601String(),
        'sync_state': syncState.storageKey,
        'remote_id': remoteId,
      };
}
