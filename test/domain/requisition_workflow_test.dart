import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/domain/requisition_workflow.dart';

final _t = DateTime.utc(2026, 10, 1);

Requisition _req({
  List<String> approvers = const ['a', 'b', 'c'],
  int required = 0,
  RequisitionStatus status = RequisitionStatus.submitted,
  List<RequisitionLine>? lines,
}) => Requisition(
  id: 'r1',
  code: 'REQ-1',
  department: 'Science',
  requestedBy: 'staff',
  requestedAt: _t,
  status: status,
  approverIds: approvers,
  approvalsRequired: required,
  createdAt: _t,
  updatedAt: _t,
  lines:
      lines ??
      [
        RequisitionLine(
          id: 'l1',
          requisitionId: 'r1',
          itemId: 'pens',
          quantityRequested: 10,
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
);

RequisitionApproval _ap(
  String who,
  ApprovalDecision decision, {
  Map<String, int> quantities = const {},
  bool superseded = false,
}) => RequisitionApproval(
  id: RequisitionApproval.idFor('r1', who),
  requisitionId: 'r1',
  approverId: who,
  decision: decision,
  decidedAt: _t,
  lineQuantities: quantities,
  superseded: superseded,
  createdAt: _t,
  updatedAt: _t,
);

void main() {
  group('deriveStatus', () {
    test('stays pending until every approver signs', () {
      final r = _req();
      expect(
        RequisitionWorkflow.deriveStatus(r, [
          _ap('a', ApprovalDecision.approved),
          _ap('b', ApprovalDecision.approved),
        ]),
        RequisitionStatus.submitted,
      );
      expect(
        RequisitionWorkflow.deriveStatus(r, [
          _ap('a', ApprovalDecision.approved),
          _ap('b', ApprovalDecision.approved),
          _ap('c', ApprovalDecision.approved),
        ]),
        RequisitionStatus.approved,
      );
    });

    test('a configured number of signatures is enough', () {
      final r = _req(required: 2);
      expect(
        RequisitionWorkflow.deriveStatus(r, [
          _ap('a', ApprovalDecision.approved),
          _ap('c', ApprovalDecision.approved),
        ]),
        RequisitionStatus.approved,
      );
    });

    test('one rejection rejects, even after others approved', () {
      expect(
        RequisitionWorkflow.deriveStatus(_req(), [
          _ap('a', ApprovalDecision.approved),
          _ap('b', ApprovalDecision.rejected),
        ]),
        RequisitionStatus.rejected,
      );
    });

    test('signatures from people not on the chain do not count', () {
      expect(
        RequisitionWorkflow.deriveStatus(_req(approvers: ['a']), [
          _ap('stranger', ApprovalDecision.approved),
          _ap('stranger', ApprovalDecision.rejected),
        ]),
        RequisitionStatus.submitted,
      );
    });

    test('an admin override approves at once', () {
      expect(
        RequisitionWorkflow.deriveStatus(_req(), [
          _ap('admin', ApprovalDecision.override),
        ]),
        RequisitionStatus.approved,
      );
    });

    test('superseded decisions are ignored', () {
      expect(
        RequisitionWorkflow.deriveStatus(_req(approvers: ['a']), [
          _ap('a', ApprovalDecision.approved, superseded: true),
        ]),
        RequisitionStatus.submitted,
      );
    });

    test('cancelled and issued requests never change', () {
      for (final status in [
        RequisitionStatus.cancelled,
        RequisitionStatus.fulfilled,
        RequisitionStatus.draft,
      ]) {
        expect(
          RequisitionWorkflow.deriveStatus(_req(status: status), [
            _ap('admin', ApprovalDecision.override),
          ]),
          status,
        );
      }
    });

    test('a request without approvers keeps the old flow', () {
      final legacy = _req(
        approvers: const [],
        status: RequisitionStatus.approved,
      );
      expect(
        RequisitionWorkflow.deriveStatus(legacy, const []),
        RequisitionStatus.approved,
      );
    });
  });

  test('approved quantity is the smallest amount anyone agreed to', () {
    final q = RequisitionWorkflow.approvedQuantities(_req(), [
      _ap('a', ApprovalDecision.approved, quantities: {'l1': 8}),
      _ap('b', ApprovalDecision.approved, quantities: {'l1': 6}),
      _ap('c', ApprovalDecision.approved),
    ]);
    expect(q, {'l1': 6});
  });

  test('isWaitingOn only lists approvers who have not decided', () {
    final r = _req();
    final approvals = [_ap('a', ApprovalDecision.approved)];
    expect(RequisitionWorkflow.isWaitingOn(r, approvals, 'a'), isFalse);
    expect(RequisitionWorkflow.isWaitingOn(r, approvals, 'b'), isTrue);
    expect(RequisitionWorkflow.isWaitingOn(r, approvals, 'z'), isFalse);
  });

  group('issuable', () {
    RequisitionLine line(String id, String item, int approved, int issued) =>
        RequisitionLine(
          id: id,
          requisitionId: 'r1',
          itemId: item,
          quantityRequested: approved,
          quantityApproved: approved,
          quantityIssued: issued,
          createdAt: _t,
          updatedAt: _t,
        );

    test('caps each line at what the store holds', () {
      final r = _req(
        status: RequisitionStatus.approved,
        lines: [line('l1', 'pens', 10, 2)],
      );
      expect(RequisitionWorkflow.issuable(r, {'pens': 5}), {'l1': 5});
      expect(RequisitionWorkflow.issuable(r, {'pens': 50}), {'l1': 8});
      expect(RequisitionWorkflow.issuable(r, const {}), {'l1': 0});
    });

    test('two lines for the same item share the stock', () {
      final r = _req(
        status: RequisitionStatus.approved,
        lines: [line('l1', 'pens', 4, 0), line('l2', 'pens', 4, 0)],
      );
      expect(RequisitionWorkflow.issuable(r, {'pens': 6}), {'l1': 4, 'l2': 2});
    });
  });
}
