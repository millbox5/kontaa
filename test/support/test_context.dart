import 'package:kontaa/data/local/dao/audit_dao.dart';
import 'package:kontaa/data/local/dao/department_dao.dart';
import 'package:kontaa/data/local/dao/inventory_dao.dart';
import 'package:kontaa/data/local/dao/licence_dao.dart';
import 'package:kontaa/data/local/dao/movement_dao.dart';
import 'package:kontaa/data/local/dao/requisition_dao.dart';
import 'package:kontaa/data/local/dao/school_dao.dart';
import 'package:kontaa/data/local/dao/stock_take_dao.dart';
import 'package:kontaa/data/local/dao/supplier_dao.dart';
import 'package:kontaa/data/local/dao/sync_dao.dart';
import 'package:kontaa/data/local/dao/user_dao.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/sync_outbox.dart';
import 'package:kontaa/data/local/sync_target.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/services/sync/sync_engine.dart';

import 'fake_transport.dart';

/// A fully wired, in-memory installation used by the data-layer tests.
class TestContext {
  TestContext._(this.db, this.outbox);

  final LocalDatabase db;
  final SyncOutbox outbox;

  late final SchoolDao school = SchoolDao(db);
  late final RoleDao roles = RoleDao(db, outbox);
  late final UserDao users = UserDao(db, outbox);
  late final CategoryDao categories = CategoryDao(db, outbox);
  late final ItemDao items = ItemDao(db, outbox);
  late final StoreDao stores = StoreDao(db, outbox);
  late final SupplierDao suppliers = SupplierDao(db, outbox);
  late final MovementDao movements = MovementDao(db, outbox);
  late final RequisitionDao requisitions = RequisitionDao(db, outbox);
  late final StockTakeDao stockTakes = StockTakeDao(db, outbox);
  late final LicenceDao licences = LicenceDao(db);
  late final SyncDao sync = SyncDao(db);
  late final AuditDao audit = AuditDao(db);
  late final DepartmentDao departments = DepartmentDao(db, outbox);

  late final SyncTargetRegistry registry = SyncTargetRegistry.fromDaos(
    categories: categories,
    stores: stores,
    items: items,
    suppliers: suppliers,
    movements: movements,
    requisitions: requisitions,
    stockTakes: stockTakes,
    roles: roles,
    users: users,
    departments: departments,
  );

  /// A sync engine wired to the given fake server.
  SyncEngine engine(FakeTransport transport, {int batchSize = 100}) =>
      SyncEngine(
        outbox: outbox,
        syncDao: sync,
        school: school,
        targets: registry,
        transport: transport,
        batchSize: batchSize,
        clock: () => DateTime.utc(2026, 5, 1, 12),
      );

  static final DateTime _epoch = DateTime.utc(2026, 1, 1);

  static Future<TestContext> create() async {
    final db = LocalDatabase.inMemory();
    await db.open();
    return TestContext._(db, SyncOutbox(db));
  }

  Future<void> dispose() => db.close();

  /// Id of a built-in role, e.g. `role_storekeeper`.
  static String roleId(UserRoleCode code) => 'role_${code.storageKey}';

  // ---------------------------------------------------------------- fixtures

  Future<Store> givenStore({
    String name = 'Main Store',
    String id = 'store_main',
    bool isDefault = true,
  }) async {
    final store = Store(
      id: id,
      // Derived from the id: a literal code would collide on the unique code
      // column and `save` would replace the previous store row.
      code: 'ST-${id.hashCode.abs() % 10000}',
      name: name,
      isDefault: isDefault,
      createdAt: _epoch,
      updatedAt: _epoch,
    );
    await stores.save(store);
    return store;
  }

  Future<Category> givenCategory({
    String name = 'Stationery',
    String id = 'cat_stationery',
  }) async {
    final category = Category(
      id: id,
      code: 'CAT-${id.hashCode.abs() % 10000}',
      name: name,
      createdAt: _epoch,
      updatedAt: _epoch,
    );
    await categories.save(category);
    return category;
  }

  Future<Item> givenItem({
    String id = 'item_exercise_book',
    required String categoryId,
    String name = 'Exercise Book',
    int reorderLevel = 10,
    ItemUnit unit = ItemUnit.piece,
    double unitCost = 500,
  }) async {
    final item = Item(
      id: id,
      // Derived from the id so two fixtures never collide on the unique code
      // column (which would make `save` replace one item with the other).
      code: 'ITM-${id.hashCode.abs() % 10000}',
      name: name,
      categoryId: categoryId,
      unit: unit,
      reorderLevel: reorderLevel,
      reorderQuantity: reorderLevel * 2,
      unitCost: unitCost,
      createdAt: _epoch,
      updatedAt: _epoch,
    );
    await items.save(item);
    return item;
  }

  /// The category + item pair most tests need.
  Future<Item> givenItemWithCategory({
    String name = 'Exercise Book',
    int reorderLevel = 10,
    double unitCost = 500,
  }) async {
    final category = await givenCategory();
    return givenItem(
      categoryId: category.id,
      name: name,
      reorderLevel: reorderLevel,
      unitCost: unitCost,
    );
  }

  /// A store and an item together — the minimum needed to record stock.
  Future<({Store store, Item item})> givenStoreAndItem({
    int reorderLevel = 10,
  }) async {
    final store = await givenStore();
    final item = await givenItemWithCategory(reorderLevel: reorderLevel);
    return (store: store, item: item);
  }

  int _movementSeq = 0;

  /// Records a stock movement, filling in the boilerplate.
  Future<StockMovement> recordMovement({
    required MovementType type,
    required String itemId,
    required String storeId,
    required int quantity,
    double unitCost = 500,
    String createdBy = 'usr_test',
    String? supplierId,
    String? requisitionId,
    String? destinationStoreId,
    DateTime? occurredAt,
  }) async {
    _movementSeq++;
    final at = occurredAt ?? _epoch;
    final movement = StockMovement(
      id: 'mov_$_movementSeq',
      type: type,
      itemId: itemId,
      storeId: storeId,
      quantity: quantity,
      unitCost: unitCost,
      occurredAt: at,
      createdBy: createdBy,
      supplierId: supplierId,
      requisitionId: requisitionId,
      destinationStoreId: destinationStoreId,
      createdAt: at,
      updatedAt: at,
    );
    await movements.save(movement);
    return movement;
  }
}
