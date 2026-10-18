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

  int get totalRequested =>
      lines.fold(0, (sum, line) => sum + line.quantityRequested);

  int get totalApproved =>
      lines.fold(0, (sum, line) => sum + line.quantityApproved);

  int get totalIssued => lines.fold(0, (sum, line) => sum + line.quantityIssued);

  /// A requisition can only be sent once it has at least one line.
  bool get canSubmit => status == RequisitionStatus.draft && lines.isNotEmpty;

  bool get canApprove => status == RequisitionStatus.submitted;

  bool get canFulfil =>
      status == RequisitionStatus.approved && totalApproved - totalIssued > 0;

  factory Requisition.fromMap(
    Map<String, Object?> map, {
    List<RequisitionLine> lines = const [],
  }) =>
      Requisition(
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
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      Requisition(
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
  }) =>
      RequisitionLine(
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
