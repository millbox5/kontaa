import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t = DateTime.utc(2026, 1, 1);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late AppData data;
  late RequisitionService service;

  Future<Item> item(
    String id,
    String? departmentId, {
    String category = 'c1',
  }) async {
    final value = Item(
      id: id,
      code: 'ITM-$id',
      name: 'Item $id',
      categoryId: category,
      departmentId: departmentId,
      unit: ItemUnit.piece,
      unitCost: 100,
      createdAt: _t,
      updatedAt: _t,
    );
    await data.items.save(value);
    return value;
  }

  Future<void> stock(String itemId, int quantity) async {
    final store = await data.ensureDefaultStore();
    await data.movements.save(
      StockMovement(
        id: data.newId(),
        type: MovementType.receipt,
        itemId: itemId,
        storeId: store.id,
        quantity: quantity,
        occurredAt: _t,
        createdBy: 'keeper',
        createdAt: _t,
        updatedAt: _t,
      ),
    );
  }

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
    for (final (id, code) in [('science', 'DEP-001'), ('kitchen', 'DEP-002')]) {
      await data.departments.save(
        Department(id: id, code: code, name: id, createdAt: _t, updatedAt: _t),
      );
    }
    await data.departments.setApprovers('science', [
      'a',
      'b',
    ], assignedBy: 'admin');
    await data.departments.setApprovers('kitchen', [
      'cook',
    ], assignedBy: 'admin');
    await item('beaker', 'science');
    await item('rice', 'kitchen');
    await item('chalk', null);
  });

  tearDown(() => data.close());

  test('a request is split per department, each with its approvers', () async {
    final created = await service.raise(
      requesterId: 'staff',
      lines: const [
        RequestedLine(itemId: 'beaker', quantity: 5),
        RequestedLine(itemId: 'rice', quantity: 20),
        RequestedLine(itemId: 'chalk', quantity: 2),
      ],
    );
    expect(created, hasLength(3));
    final science = created.firstWhere((r) => r.departmentId == 'science');
    expect(science.approverIds, ['a', 'b']);
    expect(science.status, RequisitionStatus.submitted);
    final noDepartment = created.firstWhere((r) => r.departmentId == null);
    expect(noDepartment.usesApprovalChain, isFalse);
    // Codes stay unique even within one call.
    expect(created.map((r) => r.code).toSet(), hasLength(3));
  });

  test('all approvers must sign before it is ready to issue', () async {
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'beaker', quantity: 10)],
    )).single;

    var after = await service.decide(
      requisitionId: req.id,
      userId: 'a',
      decision: ApprovalDecision.approved,
      lineQuantities: {req.lines.single.id: 6},
      canOverride: false,
      canApproveLegacy: false,
    );
    expect(after.status, RequisitionStatus.submitted);

    after = await service.decide(
      requisitionId: req.id,
      userId: 'b',
      decision: ApprovalDecision.approved,
      canOverride: false,
      canApproveLegacy: false,
    );
    expect(after.status, RequisitionStatus.approved);
    expect(after.lines.single.quantityApproved, 6);

    // The approvals are queued for sync; the derived status is not.
    final queued = await data.outbox.forRecord(
      'requisition_approvals',
      'apr_${req.id}_b',
    );
    expect(queued, isNotNull);
  });

  test('outsiders cannot decide, and rejecting needs a reason', () async {
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'beaker', quantity: 1)],
    )).single;

    expect(
      () => service.decide(
        requisitionId: req.id,
        userId: 'keeper',
        decision: ApprovalDecision.approved,
        canOverride: false,
        canApproveLegacy: true,
      ),
      throwsA(isA<RequisitionException>()),
    );
    expect(
      () => service.decide(
        requisitionId: req.id,
        userId: 'a',
        decision: ApprovalDecision.rejected,
        canOverride: false,
        canApproveLegacy: false,
      ),
      throwsA(isA<RequisitionException>()),
    );
    final rejected = await service.decide(
      requisitionId: req.id,
      userId: 'a',
      decision: ApprovalDecision.rejected,
      comment: 'Not needed',
      canOverride: false,
      canApproveLegacy: false,
    );
    expect(rejected.status, RequisitionStatus.rejected);
    expect(rejected.rejectionReason, 'Not needed');
  });

  test('an admin override approves at once', () async {
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'beaker', quantity: 3)],
    )).single;
    final after = await service.decide(
      requisitionId: req.id,
      userId: 'admin',
      decision: ApprovalDecision.override,
      comment: 'urgent',
      canOverride: true,
      canApproveLegacy: true,
    );
    expect(after.status, RequisitionStatus.approved);
  });

  test('issuing is capped by stock and completes the request', () async {
    await stock('rice', 15);
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'rice', quantity: 20)],
    )).single;
    await service.decide(
      requisitionId: req.id,
      userId: 'cook',
      decision: ApprovalDecision.approved,
      canOverride: false,
      canApproveLegacy: false,
    );
    final ready = (await data.requisitions.withLines(req.id))!;
    final lineId = ready.lines.single.id;
    expect(await service.issuable(ready), {lineId: 15});

    expect(
      () => service.issue(
        requisitionId: req.id,
        quantities: {lineId: 16},
        userId: 'k',
      ),
      throwsA(isA<RequisitionException>()),
    );
    var after = await service.issue(
      requisitionId: req.id,
      quantities: {lineId: 15},
      userId: 'k',
    );
    expect(after.status, RequisitionStatus.approved, reason: '5 still owed');
    expect(after.lines.single.quantityIssued, 15);

    await stock('rice', 10);
    after = await service.issue(
      requisitionId: req.id,
      quantities: {lineId: 5},
      userId: 'k',
    );
    expect(after.status, RequisitionStatus.fulfilled);
    final moves = await data.movements.forRequisition(req.id);
    expect(moves.map((m) => m.quantity), [15, 5]);
  });

  test('issuing before approval needs the bypass permission', () async {
    await stock('beaker', 5);
    final req = (await service.raise(
      requesterId: 'staff',
      lines: const [RequestedLine(itemId: 'beaker', quantity: 2)],
    )).single;
    final lineId = req.lines.single.id;
    expect(
      () => service.issue(
        requisitionId: req.id,
        quantities: {lineId: 2},
        userId: 'k',
      ),
      throwsA(isA<RequisitionException>()),
    );
    final after = await service.issue(
      requisitionId: req.id,
      quantities: {lineId: 2},
      userId: 'k',
      bypass: true,
    );
    expect(after.status, RequisitionStatus.fulfilled);
    expect(after.issuedWithoutApproval, isTrue);
  });

  test(
    'approvers, storekeepers and requesters get their notifications',
    () async {
      final req = (await service.raise(
        requesterId: 'staff',
        lines: const [RequestedLine(itemId: 'rice', quantity: 1)],
      )).single;

      await service.scanNotifications('cook', const {});
      var cook = await data.notifications.forUser('cook', const {});
      expect(cook.single.kind, 'approval_needed');

      await service.decide(
        requisitionId: req.id,
        userId: 'cook',
        decision: ApprovalDecision.approved,
        canOverride: false,
        canApproveLegacy: false,
      );
      cook = await data.notifications.forUser('cook', const {});
      expect(cook.single.isRead, isTrue, reason: 'acting on it clears it');

      await service.scanNotifications('keeper', {'requisitions.fulfil'});
      final keeper = await data.notifications.forUser('keeper', {
        'requisitions.fulfil',
      });
      expect(keeper.map((n) => n.kind), contains('ready_to_issue'));

      await service.scanNotifications('staff', const {});
      final staff = await data.notifications.forUser('staff', const {});
      expect(
        staff.map((n) => n.title),
        contains('Your request ${req.code} was approved'),
      );

      // Scanning again never duplicates.
      await service.scanNotifications('staff', const {});
      expect(
        await data.notifications.forUser('staff', const {}),
        hasLength(staff.length),
      );
    },
  );
}
