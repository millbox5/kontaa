import 'package:uuid/uuid.dart';

import '../../domain/models/inventory.dart';
import 'dao/audit_dao.dart';
import 'dao/department_dao.dart';
import 'dao/notification_dao.dart';
import 'dao/inventory_dao.dart';
import 'dao/licence_dao.dart';
import 'dao/movement_dao.dart';
import 'dao/requisition_dao.dart';
import 'dao/school_dao.dart';
import 'dao/stock_take_dao.dart';
import 'dao/supplier_dao.dart';
import 'dao/sync_dao.dart';
import 'dao/user_dao.dart';
import 'local_database.dart';
import 'sync_outbox.dart';
import 'workspace_registry.dart';

/// One object graph for everything that talks to the local database.
///
/// The DAOs share a [LocalDatabase] and a [SyncOutbox] so a write and its queue
/// entry always commit in the same transaction. Building them here (rather than
/// in each screen) keeps the wiring in one place and makes it trivial to swap
/// in an in-memory database for tests.
class AppData {
  AppData(this.db, {this.workspaceId = WorkspaceRegistry.defaultId})
    : outbox = SyncOutbox(db);

  final LocalDatabase db;

  /// Which school's database this is on this computer. Secrets kept outside
  /// the database (licence tokens) are namespaced by it.
  final String workspaceId;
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
  late final AuditDao audit = AuditDao(db);
  late final LicenceDao licences = LicenceDao(db);
  late final SyncDao sync = SyncDao(db);
  late final DepartmentDao departments = DepartmentDao(db, outbox);
  late final NotificationDao notifications = NotificationDao(db);

  /// Opens the on-disk database and returns a ready-to-use graph.
  static Future<AppData> open({
    String fileName = WorkspaceRegistry.defaultFile,
    String workspaceId = WorkspaceRegistry.defaultId,
  }) async {
    final db = await LocalDatabase.forApplication(fileName: fileName);
    await db.open();
    return AppData(db, workspaceId: workspaceId);
  }

  /// In-memory instance, used by tests.
  static Future<AppData> inMemory() async {
    final db = LocalDatabase.inMemory();
    await db.open();
    return AppData(db);
  }

  /// A fresh identifier for a record this device is creating.
  String newId() => _uuid.v4();

  /// The store movements are booked against, created on first use.
  ///
  /// Every installation needs at least one store: a movement without one would
  /// leave stock with nowhere to sit.
  Future<Store> ensureDefaultStore() async {
    final existing = await stores.defaultStore();
    if (existing != null) return existing;

    final now = DateTime.now().toUtc();
    final store = Store(
      id: _uuid.v4(),
      code: 'ST-001',
      name: 'Main store',
      location: '',
      custodian: '',
      isDefault: true,
      createdAt: now,
      updatedAt: now,
    );
    await stores.save(store);
    return store;
  }

  Future<void> close() => db.close();

  static const _uuid = Uuid();
}
