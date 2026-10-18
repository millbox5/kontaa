import 'model_utils.dart';

/// An append-only record of a state-changing action.
///
/// Written by the repositories rather than the UI, so every path that mutates
/// data produces an entry. Audit rows are never edited, only inserted, and they
/// are never deleted by the application.
class AuditLog {
  const AuditLog({
    required this.id,
    required this.action,
    required this.entity,
    required this.entityId,
    required this.performedBy,
    required this.performedAt,
    this.summary = '',
    this.before,
    this.after,
    this.machineId = '',
  });

  final String id;

  /// `create`, `update`, `delete`, `login`, `approve`, `activate_licence`, ...
  final String action;
  final String entity;
  final String entityId;
  final String performedBy;
  final DateTime performedAt;

  /// Human-readable one-liner shown in the audit trail table.
  final String summary;
  final Map<String, Object?>? before;
  final Map<String, Object?>? after;
  final String machineId;

  /// The fields that actually changed, computed from [before] and [after].
  Map<String, List<Object?>> get changedFields {
    final result = <String, List<Object?>>{};
    final before = this.before ?? const <String, Object?>{};
    final after = this.after ?? const <String, Object?>{};
    for (final key in {...before.keys, ...after.keys}) {
      final oldValue = before[key];
      final newValue = after[key];
      if (oldValue?.toString() != newValue?.toString()) {
        result[key] = [oldValue, newValue];
      }
    }
    return result;
  }

  factory AuditLog.fromMap(Map<String, Object?> map) => AuditLog(
        id: readString(map, 'id'),
        action: readString(map, 'action'),
        entity: readString(map, 'entity'),
        entityId: readString(map, 'entity_id'),
        performedBy: readString(map, 'performed_by'),
        performedAt: readDateTime(map, 'performed_at'),
        summary: readString(map, 'summary'),
        before: map['before'] == null ? null : readMap(map, 'before'),
        after: map['after'] == null ? null : readMap(map, 'after'),
        machineId: readString(map, 'machine_id'),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'action': action,
        'entity': entity,
        'entity_id': entityId,
        'performed_by': performedBy,
        'performed_at': encodeDateTime(performedAt),
        'summary': summary,
        'before': encodeJson(before),
        'after': encodeJson(after),
        'machine_id': machineId,
      };
}
