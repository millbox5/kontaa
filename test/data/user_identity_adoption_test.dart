import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t = DateTime.utc(2026, 1, 1);
const _departmentId = 'dept_science';
const _oldId = 'old-device-user-id';
const _serverId = 'server-canonical-user-id';
const _username = 'signer@test.local';
const _requisitionId = 'req_identity';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late AppData data;

  setUp(() async {
    data = await AppData.inMemory();
    await data.departments.save(
      Department(
        id: _departmentId,
        code: 'DEP-001',
        name: 'Science',
        createdAt: _t,
        updatedAt: _t,
      ),
    );
    await data.users.save(
      AppUser(
        id: _oldId,
        username: _username,
        fullName: 'Department Signer',
        roleId: 'role_department_head',
        email: _username,
        createdAt: _t,
        updatedAt: _t,
      ),
    );
    await data.departments.setApprovers(_departmentId, [
      _oldId,
    ], assignedBy: _oldId);
    await data.requisitions.save(
      Requisition(
        id: _requisitionId,
        code: 'REQ-2026-0001',
        department: 'Science',
        departmentId: _departmentId,
        requestedBy: _oldId,
        requestedAt: _t,
        status: RequisitionStatus.submitted,
        approverIds: const [_oldId],
        createdAt: _t,
        updatedAt: _t,
      ),
    );
  });

  tearDown(() => data.close());

  Future<void> adoptServerId() => data.users.applyRemote({
    'id': _serverId,
    'username': _username,
    'full_name': 'Department Signer',
    'role_id': 'role_department_head',
    'email': _username,
    'is_active': 1,
    'created_at': _t.toIso8601String(),
    'updated_at': _t.add(const Duration(minutes: 1)).toIso8601String(),
  });

  test('adopting the server id moves every approver reference', () async {
    expect(
      (await data.requisitions.board(waitingOn: _oldId)).map((r) => r['id']),
      [_requisitionId],
    );

    await adoptServerId();

    expect(await data.users.findById(_oldId), isNull);
    expect((await data.users.findById(_serverId))?.username, _username);
    expect(await data.departments.approverIds(_departmentId), [_serverId]);

    final requisition = await data.requisitions.findById(_requisitionId);
    expect(requisition?.requestedBy, _serverId);
    expect(requisition?.approverIds, [_serverId]);

    expect(await data.requisitions.board(waitingOn: _oldId), isEmpty);
    expect(
      (await data.requisitions.board(waitingOn: _serverId)).map((r) => r['id']),
      [_requisitionId],
    );
  });

  test('a queued approver is re-sent under the server id', () async {
    final approver = (await data.departments.approvers.forDepartment(
      _departmentId,
    )).single;

    await adoptServerId();

    final queued = await data.outbox.forRecord(
      'department_approvers',
      approver.id,
    );
    expect(queued?.payload['user_id'], _serverId);
    expect(queued?.payload['user_id'], isNot(_oldId));

    final requisition = await data.outbox.forRecord(
      'requisitions',
      _requisitionId,
    );
    expect(requisition?.payload['approver_ids'], jsonEncode([_serverId]));
    expect(requisition?.payload['requested_by'], _serverId);
  });

  test('the approval alert follows the person to the server id', () async {
    // Notifications only look at recent requests, so refresh the timestamp.
    await data.requisitions.writeLocalOnly(_requisitionId, {
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await adoptServerId();
    final service = RequisitionService(data);
    await service.scanNotifications(_oldId, const {});
    await service.scanNotifications(_serverId, const {});

    final alerts = [
      for (final notification in await data.notifications.forUser(
        _serverId,
        const {},
      ))
        if (notification.kind == 'approval_needed') notification.entityId,
    ];
    expect(alerts, [_requisitionId]);
    expect(
      (await data.notifications.forUser(
        _oldId,
        const {},
      )).where((n) => n.kind == 'approval_needed'),
      isEmpty,
    );
  });

  test(
    'an approval already given follows the person to the server id',
    () async {
      await data.requisitions.approvals.save(
        RequisitionApproval(
          id: 'apr_${_requisitionId}_$_oldId',
          requisitionId: _requisitionId,
          approverId: _oldId,
          decision: ApprovalDecision.approved,
          decidedAt: _t,
          createdAt: _t,
          updatedAt: _t,
        ),
      );

      await adoptServerId();

      final approval = (await data.requisitions.approvals.forRequisition(
        _requisitionId,
      )).single;
      expect(approval.approverId, _serverId);
      expect(await data.requisitions.board(waitingOn: _serverId), isEmpty);
    },
  );
}
