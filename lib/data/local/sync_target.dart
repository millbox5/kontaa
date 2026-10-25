import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../domain/enums.dart';
import 'dao/inventory_dao.dart';
import 'dao/movement_dao.dart';
import 'dao/requisition_dao.dart';
import 'dao/stock_take_dao.dart';
import 'dao/supplier_dao.dart';
import 'dao/user_dao.dart';

/// What the sync engine needs from a DAO, without knowing its entity type.
///
/// `BaseDao` is generic and Dart generics are invariant, so the engine cannot
/// hold a `List<BaseDao<SyncableEntity>>`. This narrow interface is the seam:
/// the engine works with [SyncTarget]s and each DAO implements it.
abstract class SyncTarget {
  /// The table/entity name used on the wire, e.g. `stock_movements`.
  String get table;

  /// Confirms the server accepted a record.
  Future<void> markSynced(String id, {int? remoteId});

  /// Sends an already-stored record back through the outbox.
  ///
  /// Returns false when the row no longer exists locally. Used when the server
  /// rejects a child because its parent never reached the server.
  Future<bool> enqueueForSync(String id);

  /// Overwrites the local row with the server's copy.
  Future<void> applyRemote(
    Map<String, Object?> row, {
    DatabaseExecutor? executor,
  });

  /// Local sync state and timestamp for one record, or null when absent.
  Future<LocalRecordState?> localState(String id);
}

/// A local record's position relative to the server.
class LocalRecordState {
  const LocalRecordState({
    required this.syncState,
    required this.updatedAt,
    required this.isDeleted,
  });

  final SyncState syncState;
  final DateTime updatedAt;
  final bool isDeleted;

  /// Whether this record still has an unsent local change.
  bool get hasUnsentChange => syncState != SyncState.synced || isDeleted;
}

/// Maps entity names to the DAOs that own them.
///
/// Adding a synced entity is one entry here rather than an edit to the engine.
/// Audit logs are deliberately absent: they are pushed but never pulled back,
/// because the machine that performed an action already has the row.
class SyncTargetRegistry {
  SyncTargetRegistry({
    required this.categories,
    required this.stores,
    required this.items,
    required this.suppliers,
    required this.movements,
    required this.requisitions,
    required this.requisitionLines,
    required this.stockTakes,
    required this.stockTakeLines,
    required this.roles,
    required this.users,
  });

  /// Builds the registry from the individual DAOs.
  factory SyncTargetRegistry.fromDaos({
    required CategoryDao categories,
    required StoreDao stores,
    required ItemDao items,
    required SupplierDao suppliers,
    required MovementDao movements,
    required RequisitionDao requisitions,
    required StockTakeDao stockTakes,
    required RoleDao roles,
    required UserDao users,
  }) => SyncTargetRegistry(
    categories: categories,
    stores: stores,
    items: items,
    suppliers: suppliers,
    movements: movements,
    requisitions: requisitions,
    requisitionLines: requisitions.lines,
    stockTakes: stockTakes,
    stockTakeLines: stockTakes.lines,
    roles: roles,
    users: users,
  );

  final SyncTarget categories;
  final SyncTarget stores;
  final SyncTarget items;
  final SyncTarget suppliers;
  final SyncTarget movements;
  final SyncTarget requisitions;
  final SyncTarget requisitionLines;
  final SyncTarget stockTakes;
  final SyncTarget stockTakeLines;
  final SyncTarget roles;
  final SyncTarget users;

  /// Entities the client pushes, in the order the server should see them.
  ///
  /// Master data precedes transactions: a movement must not arrive before the
  /// item it references, or the server's foreign keys reject it.
  List<SyncTarget> get pushOrder => [
    categories,
    stores,
    items,
    suppliers,
    roles,
    users,
    requisitions,
    requisitionLines,
    stockTakes,
    stockTakeLines,
    movements,
  ];

  /// Entities the client accepts from the server.
  List<String> get pullEntities => [
    for (final target in pushOrder) target.table,
  ];

  /// Entities applied in this order when a pulled page arrives.
  ///
  /// A page is one flat map, so the server's key order decides nothing: child
  /// rows must land after their parents or SQLite's foreign keys reject them.
  /// This is the dependency order — roles before users, categories/stores/
  /// suppliers before items, and every parent before its lines and movements.
  List<String> get pullApplyOrder => [
    roles.table,
    categories.table,
    stores.table,
    suppliers.table,
    items.table,
    users.table,
    requisitions.table,
    stockTakes.table,
    requisitionLines.table,
    stockTakeLines.table,
    movements.table,
  ];

  /// Lookup by wire name.
  SyncTarget? operator [](String entity) {
    for (final target in pushOrder) {
      if (target.table == entity) return target;
    }
    return null;
  }

  Map<String, SyncTarget> get byTable => {
    for (final target in pushOrder) target.table: target,
  };
}
