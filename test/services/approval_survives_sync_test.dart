import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/sync_target.dart';
import 'package:kontaa/data/remote/sync_mock.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';
import 'package:kontaa/services/sync/sync_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t = DateTime.utc(2026, 1, 1);

/// An approval must still be there after the request is synced and issued:
/// the printed form shows who signed.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late AppData data;
  late RequisitionService service;

  SyncEngine engine() => SyncEngine(
    outbox: data.outbox,
    syncDao: data.sync,
    school: data.school,
    targets: SyncTargetRegistry.fromDaos(
      categories: data.categories,
      stores: data.stores,
      items: data.items,
      suppliers: data.suppliers,
      movements: data.movements,
      requisitions: data.requisitions,
      stockTakes: data.stockTakes,
      roles: data.roles,
      users: data.users,
      departments: data.departments,
    ),
    transport: const MockSyncTransport(),
  );

  setUp(() async {
    data = await AppData.inMemory();
    service = RequisitionService(data);
    await data.categories.save(
      Category(
        id: 'c1',
        code: 'CAT-1',
        name: 'Lab',
        createdAt: _t,
        updatedAt: _t,
      ),
    );
    await data.departments.save(
      Department(
        id: 'lang',
        code: 'DEP-1',
        name: 'Languages',
        createdAt: _t,
        updatedAt: _t,
      ),
    );
    await data.departments.setApprovers('lang', ['alice'], assignedBy: 'alice');
    await data.items.save(
      Item(
        id: 'markers',
        code: 'ITM-1',
        name: 'Markers',
        categoryId: 'c1',
        departmentId: 'lang',
        unit: ItemUnit.box,
        unitCost: 100,
        createdAt: _t,
        updatedAt: _t,
      ),
    );
    final store = await data.ensureDefaultStore();
    await data.movements.save(
      StockMovement(
        id: data.newId(),
        type: MovementType.receipt,
        itemId: 'markers',
        storeId: store.id,
        quantity: 4,
        occurredAt: _t,
        createdBy: 'keeper',
        createdAt: _t,
        updatedAt: _t,
      ),
    );
  });

  tearDown(() => data.close());

  test('an approval survives sync and issuing', () async {
    final req = (await service.raise(
      requesterId: 'alice',
      lines: const [RequestedLine(itemId: 'markers', quantity: 5)],
    )).single;
    await service.decide(
      requisitionId: req.id,
      userId: 'alice',
      decision: ApprovalDecision.approved,
      canOverride: true,
      canApproveLegacy: true,
    );
    Future<int> count() async =>
        (await data.requisitions.approvals.forRequisition(req.id)).length;
    expect(await count(), 1, reason: 'after approving');

    await engine().run();
    expect(await count(), 1, reason: 'after sync');

    final ready = (await data.requisitions.withLines(req.id))!;
    await service.issue(
      requisitionId: req.id,
      quantities: {ready.lines.single.id: 4},
      userId: 'alice',
    );
    expect(await count(), 1, reason: 'after issuing');

    await engine().run();
    expect(await count(), 1, reason: 'after the second sync');
  });
}
