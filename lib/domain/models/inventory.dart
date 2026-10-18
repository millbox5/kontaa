import 'base_entity.dart';
import 'model_utils.dart';
import '../enums.dart';

/// A logical grouping of items (Stationery, Cleaning, Lab, Sports, ...).
class Category extends SyncableEntity {
  const Category({
    required super.id,
    required this.code,
    required this.name,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.description = '',
    this.iconName,
    this.isActive = true,
  });

  final String code;
  final String name;
  final String description;
  final String? iconName;
  final bool isActive;

  factory Category.fromMap(Map<String, Object?> map) => Category(
        id: readString(map, 'id'),
        code: readString(map, 'code'),
        name: readString(map, 'name'),
        description: readString(map, 'description'),
        iconName: readStringOrNull(map, 'icon_name'),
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
        'icon_name': iconName,
        'is_active': isActive ? 1 : 0,
      };

  Category copyWith({
    String? code,
    String? name,
    String? description,
    String? iconName,
    bool? isActive,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      Category(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        description: description ?? this.description,
        iconName: iconName ?? this.iconName,
        isActive: isActive ?? this.isActive,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}

/// A stockable item held in a store.
class Item extends SyncableEntity {
  const Item({
    required super.id,
    required this.code,
    required this.name,
    required this.categoryId,
    required this.unit,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.description = '',
    this.barcode,
    this.supplierId,
    this.reorderLevel = 0,
    this.reorderQuantity = 0,
    this.unitCost = 0,
    this.isActive = true,
  });

  final String code;
  final String name;
  final String categoryId;
  final String description;
  final String? barcode;

  /// The supplier this item is usually bought from; pre-fills receipts.
  final String? supplierId;
  final ItemUnit unit;

  /// Quantity at or below which the item is flagged for reordering.
  final int reorderLevel;

  /// Suggested quantity to order when restocking.
  final int reorderQuantity;

  /// Last known unit cost, in [School.currency].
  final double unitCost;
  final bool isActive;

  factory Item.fromMap(Map<String, Object?> map) => Item(
        id: readString(map, 'id'),
        code: readString(map, 'code'),
        name: readString(map, 'name'),
        categoryId: readString(map, 'category_id'),
        description: readString(map, 'description'),
        barcode: readStringOrNull(map, 'barcode'),
        supplierId: readStringOrNull(map, 'supplier_id'),
        unit: ItemUnit.fromStorage(readString(map, 'unit')),
        reorderLevel: readInt(map, 'reorder_level'),
        reorderQuantity: readInt(map, 'reorder_quantity'),
        unitCost: readDouble(map, 'unit_cost'),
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
        'category_id': categoryId,
        'description': description,
        'barcode': barcode,
        'supplier_id': supplierId,
        'unit': unit.storageKey,
        'reorder_level': reorderLevel,
        'reorder_quantity': reorderQuantity,
        'unit_cost': unitCost,
        'is_active': isActive ? 1 : 0,
      };

  Item copyWith({
    String? code,
    String? name,
    String? categoryId,
    String? description,
    String? barcode,
    String? supplierId,
    ItemUnit? unit,
    int? reorderLevel,
    int? reorderQuantity,
    double? unitCost,
    bool? isActive,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      Item(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        categoryId: categoryId ?? this.categoryId,
        description: description ?? this.description,
        barcode: barcode ?? this.barcode,
        supplierId: supplierId ?? this.supplierId,
        unit: unit ?? this.unit,
        reorderLevel: reorderLevel ?? this.reorderLevel,
        reorderQuantity: reorderQuantity ?? this.reorderQuantity,
        unitCost: unitCost ?? this.unitCost,
        isActive: isActive ?? this.isActive,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}

/// A physical location where stock is kept (main store, kitchen, lab, ...).
class Store extends SyncableEntity {
  const Store({
    required super.id,
    required this.code,
    required this.name,
    required super.createdAt,
    required super.updatedAt,
    super.deletedAt,
    super.syncState,
    super.remoteId,
    this.location = '',
    this.custodian = '',
    this.isDefault = false,
  });

  final String code;
  final String name;
  final String location;
  final String custodian;
  final bool isDefault;

  factory Store.fromMap(Map<String, Object?> map) => Store(
        id: readString(map, 'id'),
        code: readString(map, 'code'),
        name: readString(map, 'name'),
        location: readString(map, 'location'),
        custodian: readString(map, 'custodian'),
        isDefault: readBool(map, 'is_default'),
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
        'location': location,
        'custodian': custodian,
        'is_default': isDefault ? 1 : 0,
      };

  Store copyWith({
    String? code,
    String? name,
    String? location,
    String? custodian,
    bool? isDefault,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncState? syncState,
    int? remoteId,
  }) =>
      Store(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        location: location ?? this.location,
        custodian: custodian ?? this.custodian,
        isDefault: isDefault ?? this.isDefault,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        syncState: syncState ?? this.syncState,
        remoteId: remoteId ?? this.remoteId,
      );
}

/// Current on-hand position for one item in one store.
///
/// A projection derived from [StockMovement] rows, not a stored entity, so it
/// is never queued for sync on its own.
class StockLevel {
  const StockLevel({
    required this.itemId,
    required this.storeId,
    required this.quantity,
    required this.value,
    this.itemCode = '',
    this.itemName = '',
    this.categoryId = '',
    this.categoryName = '',
    this.supplierId = '',
    this.supplierName = '',
    this.storeName = '',
    this.unit = ItemUnit.piece,
    this.reorderLevel = 0,
    this.lastMovementAt,
  });

  final String itemId;
  final String storeId;
  final int quantity;
  final double value;
  final String itemCode;
  final String itemName;
  final String categoryId;
  final String categoryName;
  final String supplierId;
  final String supplierName;
  final String storeName;
  final ItemUnit unit;
  final int reorderLevel;
  final DateTime? lastMovementAt;

  double get unitCost => quantity == 0 ? 0 : value / quantity;

  bool get isOutOfStock => quantity <= 0;

  /// Below the reorder level *and* the school actually set one.
  ///
  /// An item with no reorder level is never "low" — flagging every zero-level
  /// item would make the warning meaningless.
  bool get isBelowReorder => reorderLevel > 0 && quantity <= reorderLevel;

  factory StockLevel.fromMap(Map<String, Object?> map) => StockLevel(
        itemId: readString(map, 'item_id'),
        storeId: readString(map, 'store_id'),
        quantity: readInt(map, 'quantity'),
        value: readDouble(map, 'value'),
        itemCode: readString(map, 'item_code'),
        itemName: readString(map, 'item_name'),
        categoryId: readString(map, 'category_id'),
        categoryName: readString(map, 'category_name'),
        supplierId: readString(map, 'supplier_id'),
        supplierName: readString(map, 'supplier_name'),
        storeName: readString(map, 'store_name'),
        unit: ItemUnit.fromStorage(readString(map, 'unit')),
        reorderLevel: readInt(map, 'reorder_level'),
        lastMovementAt: readDateTimeOrNull(map, 'last_movement_at'),
      );
}
