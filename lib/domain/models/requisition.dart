import 'dart:convert';

import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';

/// A department's request for stock from the store.
///
/// Flow: draft -> submitted -> approved/rejected -> fulfilled.
class Requisition extends SyncableEntity {
  const Requisition({
    required this.code,
    required this.department,
    required this.requestedBy,
    required this.requestedAt,
    required super.id,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.status = RequisitionStatus.draft,
    this.purpose = '',
    this.storeId = '',
    this.approvedBy,
    this.approvedAt,
    this.rejectionReason,
    this.fulfilledAt,
    this.fulfilledBy,
    this.lines = const [],
    this.departmentId,
    this.approverIds = const [],
    this.approvalsRequired = 0,
    this.readyAt,
    this.overrideBy,
    this.overrideReason = '',
    this.issuedWithoutApproval = false,
    this.stockFlag = '',
  });

  final String code;
  final String department;
  final String requestedBy;
  final DateTime requestedAt;
  final RequisitionStatus status;
  final String purpose;
  final String storeId;
  final String? approvedBy;
  final DateTime? approvedAt;
  final String? rejectionReason;
  final DateTime? fulfilledAt;
  final String? fulfilledBy;
  final List<RequisitionLine> lines;

  /// The department whose approvers sign this request.
  final String? departmentId;

  /// Who must sign, copied from the department when the request was
  /// submitted. Later changes to the department do not move the goalposts.
  final List<String> approverIds;

  /// Signatures needed. Zero with no [approverIds] means the request follows
  /// the old single-approver flow.
  final int approvalsRequired;

  /// When the last needed signature landed.
  final DateTime? readyAt;
  final String? overrideBy;
  final String overrideReason;

  /// Stock was issued before the approvals were complete.
  final bool issuedWithoutApproval;

  /// Set by the server when issuing pushed the store below zero.
  final String stockFlag;

  /// Whether this request goes through department approvers.
  bool get usesApprovalChain => approverIds.isNotEmpty;

  int get totalRequested =>
      lines.fold(0, (sum, line) => sum + line.quantityRequested);

  int get totalApproved =>
      lines.fold(0, (sum, line) => sum + line.quantityApproved);

  int get totalIssued =>
      lines.fold(0, (sum, line) => sum + line.quantityIssued);

  /// A requisition can only be sent once it has at least one line.
  bool get canSubmit => status == RequisitionStatus.draft && lines.isNotEmpty;

  bool get canApprove => status == RequisitionStatus.submitted;

  bool get canFulfil =>
      status == RequisitionStatus.approved && totalApproved - totalIssued > 0;

  factory Requisition.fromMap(
    Map<String, Object?> map, {
    List<RequisitionLine> lines = const [],
  }) => Requisition(
    id: readString(map, 'id'),
    code: readString(map, 'code'),
    department: readString(map, 'department'),
    requestedBy: readString(map, 'requested_by'),
    requestedAt: readDateTime(map, 'requested_at'),
    status: RequisitionStatus.fromStorage(readString(map, 'status')),
    purpose: readString(map, 'purpose'),
    storeId: readString(map, 'store_id'),
    approvedBy: readStringOrNull(map, 'approved_by'),
    approvedAt: readDateTimeOrNull(map, 'approved_at'),
    rejectionReason: readStringOrNull(map, 'rejection_reason'),
    fulfilledAt: readDateTimeOrNull(map, 'fulfilled_at'),
    fulfilledBy: readStringOrNull(map, 'fulfilled_by'),
    lines: lines,
    departmentId: readStringOrNull(map, 'department_id'),
    approverIds: readStringList(map, 'approver_ids'),
    approvalsRequired: readInt(map, 'approvals_required'),
    readyAt: readDateTimeOrNull(map, 'ready_at'),
    overrideBy: readStringOrNull(map, 'override_by'),
    overrideReason: readString(map, 'override_reason'),
    issuedWithoutApproval: readBool(map, 'issued_without_approval'),
    stockFlag: readString(map, 'stock_flag'),
    createdAt: readDateTime(map, 'created_at'),
    updatedAt: readDateTime(map, 'updated_at'),
    deletedAt: readDateTimeOrNull(map, 'deleted_at'),
    syncState: SyncState.fromStorage(readString(map, 'sync_state')),
    remoteId: readIntOrNull(map, 'remote_id'),
  );

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'code': code,
    'department': department,
    'requested_by': requestedBy,
    'requested_at': encodeDateTime(requestedAt),
    'status': status.storageKey,
    'purpose': purpose,
    'store_id': storeId,
    'approved_by': approvedBy,
    'approved_at': encodeDateTimeOrNull(approvedAt),
    'rejection_reason': rejectionReason,
    'fulfilled_at': encodeDateTimeOrNull(fulfilledAt),
    'fulfilled_by': fulfilledBy,
    'department_id': departmentId,
    'approver_ids': jsonEncode(approverIds),
    'approvals_required': approvalsRequired,
    'ready_at': encodeDateTimeOrNull(readyAt),
    'override_by': overrideBy,
    'override_reason': overrideReason,
    'issued_without_approval': issuedWithoutApproval ? 1 : 0,
    'stock_flag': stockFlag,
  };

  Requisition copyWith({
    String? code,
    String? department,
    String? requestedBy,
    DateTime? requestedAt,
    RequisitionStatus? status,
    String? purpose,
    String? storeId,
    String? approvedBy,
    DateTime? approvedAt,
    String? rejectionReason,
    DateTime? fulfilledAt,
    String? fulfilledBy,
    List<RequisitionLine>? lines,
    String? departmentId,
    List<String>? approverIds,
    int? approvalsRequired,
    DateTime? readyAt,
    String? overrideBy,
    String? overrideReason,
    bool? issuedWithoutApproval,
    String? stockFlag,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) => Requisition(
    id: id,
    code: code ?? this.code,
    department: department ?? this.department,
    requestedBy: requestedBy ?? this.requestedBy,
    requestedAt: requestedAt ?? this.requestedAt,
    status: status ?? this.status,
    purpose: purpose ?? this.purpose,
    storeId: storeId ?? this.storeId,
    approvedBy: approvedBy ?? this.approvedBy,
    approvedAt: approvedAt ?? this.approvedAt,
    rejectionReason: rejectionReason ?? this.rejectionReason,
    fulfilledAt: fulfilledAt ?? this.fulfilledAt,
    fulfilledBy: fulfilledBy ?? this.fulfilledBy,
    lines: lines ?? this.lines,
    departmentId: departmentId ?? this.departmentId,
    approverIds: approverIds ?? this.approverIds,
    approvalsRequired: approvalsRequired ?? this.approvalsRequired,
    readyAt: readyAt ?? this.readyAt,
    overrideBy: overrideBy ?? this.overrideBy,
    overrideReason: overrideReason ?? this.overrideReason,
    issuedWithoutApproval: issuedWithoutApproval ?? this.issuedWithoutApproval,
    stockFlag: stockFlag ?? this.stockFlag,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    syncState: syncState ?? this.syncState,
    remoteId: remoteId ?? this.remoteId,
  );
}

/// One requested item inside a [Requisition].
class RequisitionLine extends SyncableEntity {
  const RequisitionLine({
    required super.id,
    required this.requisitionId,
    required this.itemId,
    required this.quantityRequested,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.quantityApproved = 0,
    this.quantityIssued = 0,
    this.note = '',
  });

  final String requisitionId;
  final String itemId;
  final int quantityRequested;

  /// Filled by the approver. Defaults to the requested amount on approval.
  final int quantityApproved;

  /// Increases as the store issues stock against this line.
  final int quantityIssued;
  final String note;

  int get outstanding => (quantityApproved - quantityIssued).clamp(0, 1 << 31);

  bool get isFullyIssued => quantityIssued >= quantityApproved;

  factory RequisitionLine.fromMap(Map<String, Object?> map) => RequisitionLine(
    id: readString(map, 'id'),
    requisitionId: readString(map, 'requisition_id'),
    itemId: readString(map, 'item_id'),
    quantityRequested: readInt(map, 'quantity_requested'),
    quantityApproved: readInt(map, 'quantity_approved'),
    quantityIssued: readInt(map, 'quantity_issued'),
    note: readString(map, 'note'),
    createdAt: readDateTime(map, 'created_at'),
    updatedAt: readDateTime(map, 'updated_at'),
    deletedAt: readDateTimeOrNull(map, 'deleted_at'),
    syncState: SyncState.fromStorage(readString(map, 'sync_state')),
    remoteId: readIntOrNull(map, 'remote_id'),
  );

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'requisition_id': requisitionId,
    'item_id': itemId,
    'quantity_requested': quantityRequested,
    'quantity_approved': quantityApproved,
    'quantity_issued': quantityIssued,
    'note': note,
  };

  RequisitionLine copyWith({
    int? quantityRequested,
    int? quantityApproved,
    int? quantityIssued,
    String? note,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) => RequisitionLine(
    id: id,
    requisitionId: requisitionId,
    itemId: itemId,
    quantityRequested: quantityRequested ?? this.quantityRequested,
    quantityApproved: quantityApproved ?? this.quantityApproved,
    quantityIssued: quantityIssued ?? this.quantityIssued,
    note: note ?? this.note,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    syncState: syncState ?? this.syncState,
    remoteId: remoteId ?? this.remoteId,
  );
}

/// One approver's decision on a [Requisition].
///
/// Each approver only ever writes their own row, so approvals made on
/// different machines while offline never overwrite each other.
class RequisitionApproval extends SyncableEntity {
  const RequisitionApproval({
    required super.id,
    required this.requisitionId,
    required this.approverId,
    required this.decision,
    required this.decidedAt,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.comment = '',
    this.lineQuantities = const {},
    this.superseded = false,
  });

  /// One decision per person per requisition. The same approver deciding on
  /// two machines writes the same row, which is safe.
  static String idFor(String requisitionId, String approverId) =>
      'apr_${requisitionId}_$approverId';

  final String requisitionId;
  final String approverId;
  final ApprovalDecision decision;
  final DateTime decidedAt;

  /// Required when rejecting.
  final String comment;

  /// Quantities this approver agreed to, by line id. A line left out is
  /// approved in full.
  final Map<String, int> lineQuantities;

  /// The decision arrived after the requisition was already closed. Kept for
  /// the audit trail, ignored when working out the status.
  final bool superseded;

  factory RequisitionApproval.fromMap(Map<String, Object?> map) =>
      RequisitionApproval(
        id: readString(map, 'id'),
        requisitionId: readString(map, 'requisition_id'),
        approverId: readString(map, 'approver_id'),
        decision: ApprovalDecision.fromStorage(readString(map, 'decision')),
        decidedAt: readDateTime(map, 'decided_at'),
        comment: readString(map, 'comment'),
        lineQuantities: {
          for (final entry in readMap(map, 'line_quantities').entries)
            if (entry.value is num) entry.key: (entry.value as num).toInt(),
        },
        superseded: readBool(map, 'superseded'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
        deletedAt: readDateTimeOrNull(map, 'deleted_at'),
        syncState: SyncState.fromStorage(readString(map, 'sync_state')),
        remoteId: readIntOrNull(map, 'remote_id'),
      );

  Map<String, Object?> toMap() => {
    ...baseToMap(),
    'requisition_id': requisitionId,
    'approver_id': approverId,
    'decision': decision.storageKey,
    'comment': comment,
    'line_quantities': jsonEncode(lineQuantities),
    'decided_at': encodeDateTime(decidedAt),
    'superseded': superseded ? 1 : 0,
  };
}
