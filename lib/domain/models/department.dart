import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';

/// A part of the school that owns items and approves requests for them
/// (Science, Kitchen, Sports, ...).
class Department extends SyncableEntity {
  const Department({
    required super.id,
    required this.code,
    required this.name,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.description = '',
    this.approvalsRequired = 0,
    this.maxApprovers = defaultMaxApprovers,
    this.isActive = true,
  });

  /// How many approvers a department may have unless the admin changes it.
  static const int defaultMaxApprovers = 5;

  final String code;
  final String name;
  final String description;

  /// Signatures needed before a request is ready to issue.
  ///
  /// Zero means "every assigned approver", which is the default rule.
  final int approvalsRequired;
  final int maxApprovers;
  final bool isActive;

  /// The signatures needed when [approverCount] people are assigned.
  int requiredFor(int approverCount) {
    if (approverCount <= 0) return 0;
    if (approvalsRequired <= 0) return approverCount;
    return approvalsRequired.clamp(1, approverCount);
  }

  factory Department.fromMap(Map<String, Object?> map) => Department(
    id: readString(map, 'id'),
    code: readString(map, 'code'),
    name: readString(map, 'name'),
    description: readString(map, 'description'),
    approvalsRequired: readInt(map, 'approvals_required'),
    maxApprovers: readInt(map, 'max_approvers', fallback: defaultMaxApprovers),
    isActive: readBool(map, 'is_active', fallback: true),
    createdAt: readDateTime(map, 'created_at'),
    updatedAt: readDateTime(map, 'updated_at'),
    deletedAt: readDateTimeOrNull(map, 'deleted_at'),
    syncState: SyncState.fromStorage(readString(map, 'sync_state')),
    remoteId: readIntOrNull(map, 'remote_id'),
  );

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'code': code,
    'name': name,
    'description': description,
    'approvals_required': approvalsRequired,
    'max_approvers': maxApprovers,
    'is_active': isActive ? 1 : 0,
  };

  Department copyWith({
    String? name,
    String? description,
    int? approvalsRequired,
    int? maxApprovers,
    bool? isActive,
    DateTime? updatedAt,
  }) => Department(
    id: id,
    code: code,
    name: name ?? this.name,
    description: description ?? this.description,
    approvalsRequired: approvalsRequired ?? this.approvalsRequired,
    maxApprovers: maxApprovers ?? this.maxApprovers,
    isActive: isActive ?? this.isActive,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    syncState: syncState,
    remoteId: remoteId,
  );
}

/// One person who signs requests for a department.
class DepartmentApprover extends SyncableEntity {
  const DepartmentApprover({
    required super.id,
    required this.departmentId,
    required this.userId,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.position = 0,
    this.assignedBy = '',
    this.signLabel = '',
    this.title = '',
  });

  /// What the paper form prints above this signer, e.g. "Verified by".
  final String signLabel;

  /// Their position as printed on the form, e.g. "Head of Department/Sector".
  final String title;

  /// The same person on the same department always gets the same id, so two
  /// admins assigning them offline produce one row, not two.
  static String idFor(String departmentId, String userId) =>
      'dap_${departmentId}_$userId';

  final String departmentId;
  final String userId;

  /// Order on the approval chain, smallest first.
  final int position;
  final String assignedBy;

  factory DepartmentApprover.fromMap(Map<String, Object?> map) =>
      DepartmentApprover(
        id: readString(map, 'id'),
        departmentId: readString(map, 'department_id'),
        userId: readString(map, 'user_id'),
        position: readInt(map, 'position'),
        assignedBy: readString(map, 'assigned_by'),
        signLabel: readString(map, 'sign_label'),
        title: readString(map, 'title'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
        deletedAt: readDateTimeOrNull(map, 'deleted_at'),
        syncState: SyncState.fromStorage(readString(map, 'sync_state')),
        remoteId: readIntOrNull(map, 'remote_id'),
      );

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'department_id': departmentId,
    'user_id': userId,
    'position': position,
    'assigned_by': assignedBy,
    'sign_label': signLabel,
    'title': title,
  };
}

/// Where a department's signers sit on the school's paper requisition form,
/// in approval order. Every signer approves before the store issues, so each
/// place is an approval ("Verified", "Approved", "Checked"), never a receipt. A signer whose position was never set takes the one for
/// their place in the chain.
class FormSignerPlaces {
  FormSignerPlaces._();

  static const List<({String label, String title})> defaults = [
    (label: 'Verified by', title: 'Head of Department/Sector'),
    (label: 'Verified by', title: 'Logistics officer'),
    (label: 'Approved by', title: 'Head teacher'),
    (label: 'Checked by', title: 'DHT in charge of studies'),
    (label: 'Verified by', title: 'Bursar'),
  ];

  /// What a signer may be printed as.
  static const List<String> labels = [
    'Verified by',
    'Approved by',
    'Checked by',
  ];

  /// The default place for the signer at [index] (0 = first to approve).
  static ({String label, String title}) forIndex(int index) =>
      defaults[index.clamp(0, defaults.length - 1)];
}
