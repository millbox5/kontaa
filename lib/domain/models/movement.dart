import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';

/// A single, immutable-in-spirit stock transaction.
///
/// Stock on hand is always the sum of movements for an item/store pair; nothing
/// mutates a running balance. Corrections are new movements, never edits —
/// which keeps the audit trail truthful and makes sync conflict-free enough to
/// resolve by comparing [updatedAt].
class StockMovement extends SyncableEntity {
  const StockMovement({
    required super.id,
    required this.type,
    required this.itemId,
    required this.storeId,
    required this.quantity,
    required this.occurredAt,
    required this.createdBy,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.unitCost = 0,
    this.reference = '',
    this.lotNumber,
    this.supplierId,
    this.requisitionId,
    this.destinationStoreId,
    this.note = '',
    this.approvedBy,
    this.approvedAt,
    this.documentPath,
  });

  final MovementType type;
  final String itemId;
  final String storeId;

  /// Positive for every type except [MovementType.adjustment], which carries
  /// the variance reported by a stock take and may be negative.
  final int quantity;
  final double unitCost;
  final DateTime occurredAt;
  final String createdBy;
  final String reference;
  final String? lotNumber;
  final String? supplierId;
  final String? requisitionId;

  /// Only set for [MovementType.transfer].
  final String? destinationStoreId;
  final String note;
  final String? approvedBy;
  final DateTime? approvedAt;

  /// Path to a scanned delivery note or issue voucher.
  final String? documentPath;

  double get totalValue => unitCost * quantity;

  bool get isApproved => approvedAt != null;

  /// Transfers and disposals change the value of the store and therefore need
  /// a second pair of eyes.
  bool get requiresApproval =>
      type == MovementType.disposal || type == MovementType.adjustment;

  factory StockMovement.fromMap(Map<String, Object?> map) => StockMovement(
        id: readString(map, 'id'),
        type: MovementType.fromStorage(readString(map, 'type')),
        itemId: readString(map, 'item_id'),
        storeId: readString(map, 'store_id'),
        quantity: readInt(map, 'quantity'),
        unitCost: readDouble(map, 'unit_cost'),
        occurredAt: readDateTime(map, 'occurred_at'),
        reference: readString(map, 'reference'),
        lotNumber: readStringOrNull(map, 'lot_number'),
        supplierId: readStringOrNull(map, 'supplier_id'),
        requisitionId: readStringOrNull(map, 'requisition_id'),
        destinationStoreId: readStringOrNull(map, 'destination_store_id'),
        note: readString(map, 'note'),
        createdBy: readString(map, 'created_by'),
        approvedBy: readStringOrNull(map, 'approved_by'),
        approvedAt: readDateTimeOrNull(map, 'approved_at'),
        documentPath: readStringOrNull(map, 'document_path'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
        deletedAt: readDateTimeOrNull(map, 'deleted_at'),
        syncState: SyncState.fromStorage(readString(map, 'sync_state')),
        remoteId: readIntOrNull(map, 'remote_id'),
      );

  Map<String, Object?> toMap() => {
        ...baseToMap(),
        'type': type.storageKey,
        'item_id': itemId,
        'store_id': storeId,
        'quantity': quantity,
        'unit_cost': unitCost,
        'occurred_at': encodeDateTime(occurredAt),
        'reference': reference,
        'lot_number': lotNumber,
        'supplier_id': supplierId,
        'requisition_id': requisitionId,
        'destination_store_id': destinationStoreId,
        'note': note,
        'created_by': createdBy,
        'approved_by': approvedBy,
        'approved_at': encodeDateTimeOrNull(approvedAt),
        'document_path': documentPath,
      };

  StockMovement copyWith({
    MovementType? type,
    String? itemId,
    String? storeId,
    int? quantity,
    double? unitCost,
    DateTime? occurredAt,
    String? reference,
    String? lotNumber,
    String? supplierId,
    String? requisitionId,
    String? destinationStoreId,
    String? note,
    String? approvedBy,
    DateTime? approvedAt,
    String? documentPath,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      StockMovement(
        id: id,
        type: type ?? this.type,
        itemId: itemId ?? this.itemId,
        storeId: storeId ?? this.storeId,
        quantity: quantity ?? this.quantity,
        unitCost: unitCost ?? this.unitCost,
        occurredAt: occurredAt ?? this.occurredAt,
        reference: reference ?? this.reference,
        lotNumber: lotNumber ?? this.lotNumber,
        supplierId: supplierId ?? this.supplierId,
        requisitionId: requisitionId ?? this.requisitionId,
        destinationStoreId: destinationStoreId ?? this.destinationStoreId,
        note: note ?? this.note,
        createdBy: createdBy,
        approvedBy: approvedBy ?? this.approvedBy,
        approvedAt: approvedAt ?? this.approvedAt,
        documentPath: documentPath ?? this.documentPath,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}

/// A physical count of one store on one date.
class StockTake extends SyncableEntity {
  const StockTake({
    required this.code,
    required this.storeId,
    required this.takenAt,
    required this.createdBy,
    required super.id,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.status = StockTakeStatus.draft,
    this.note = '',
    this.completedAt,
    this.completedBy,
    this.lines = const [],
  });

  final String code;
  final String storeId;
  final DateTime takenAt;
  final String createdBy;
  final StockTakeStatus status;
  final String note;
  final DateTime? completedAt;
  final String? completedBy;
  final List<StockTakeLine> lines;

  int get totalVariance =>
      lines.fold(0, (sum, line) => sum + line.variance);

  bool get hasVariance => lines.any((line) => line.variance != 0);

  factory StockTake.fromMap(
    Map<String, Object?> map, {
    List<StockTakeLine> lines = const [],
  }) =>
      StockTake(
        id: readString(map, 'id'),
        code: readString(map, 'code'),
        storeId: readString(map, 'store_id'),
        takenAt: readDateTime(map, 'taken_at'),
        createdBy: readString(map, 'created_by'),
        status: StockTakeStatus.fromStorage(readString(map, 'status')),
        note: readString(map, 'note'),
        completedAt: readDateTimeOrNull(map, 'completed_at'),
        completedBy: readStringOrNull(map, 'completed_by'),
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
        'store_id': storeId,
        'taken_at': encodeDateTime(takenAt),
        'created_by': createdBy,
        'status': status.storageKey,
        'note': note,
        'completed_at': encodeDateTimeOrNull(completedAt),
        'completed_by': completedBy,
      };

  StockTake copyWith({
    String? code,
    String? storeId,
    DateTime? takenAt,
    StockTakeStatus? status,
    String? note,
    DateTime? completedAt,
    String? completedBy,
    List<StockTakeLine>? lines,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      StockTake(
        id: id,
        code: code ?? this.code,
        storeId: storeId ?? this.storeId,
        takenAt: takenAt ?? this.takenAt,
        createdBy: createdBy,
        status: status ?? this.status,
        note: note ?? this.note,
        completedAt: completedAt ?? this.completedAt,
        completedBy: completedBy ?? this.completedBy,
        lines: lines ?? this.lines,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}

/// One counted item inside a [StockTake].
class StockTakeLine extends SyncableEntity {
  const StockTakeLine({
    required super.id,
    required this.stockTakeId,
    required this.itemId,
    required this.countedQuantity,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.systemQuantity = 0,
    this.note = '',
  });

  final String stockTakeId;
  final String itemId;

  /// What the ledger said before counting.
  final int systemQuantity;
  final int countedQuantity;
  final String note;

  /// Positive means more stock found than the ledger expected.
  int get variance => countedQuantity - systemQuantity;

  factory StockTakeLine.fromMap(Map<String, Object?> map) => StockTakeLine(
        id: readString(map, 'id'),
        stockTakeId: readString(map, 'stock_take_id'),
        itemId: readString(map, 'item_id'),
        systemQuantity: readInt(map, 'system_quantity'),
        countedQuantity: readInt(map, 'counted_quantity'),
        note: readString(map, 'note'),
        createdAt: readDateTime(map, 'created_at'),
        updatedAt: readDateTime(map, 'updated_at'),
        deletedAt: readDateTimeOrNull(map, 'deleted_at'),
        syncState: SyncState.fromStorage(readString(map, 'sync_state')),
        remoteId: readIntOrNull(map, 'remote_id'),
      );

  Map<String, Object?> toMap() => {
        ...baseToMap(),
        'stock_take_id': stockTakeId,
        'item_id': itemId,
        'system_quantity': systemQuantity,
        'counted_quantity': countedQuantity,
        'note': note,
      };
}
