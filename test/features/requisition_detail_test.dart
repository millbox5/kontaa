import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/features/requisitions/requisitions_screen.dart';

void main() {
  testWidgets('a requisition opens its header and lines', (tester) async {
    const row = <String, Object?>{
      'id': 'req_1',
      'code': 'REQ-2026-0007',
      'status': 'approved',
      'department': 'Sciences',
      'purpose': 'Practical books',
      'requester_name': 'Alice Mukamana',
      'approver_name': 'Bob Nkurunziza',
      'requested_at': '2026-04-01T10:00:00Z',
      'approved_at': '2026-04-02T09:30:00Z',
      'line_count': 1,
    };
    const lines = <Map<String, Object?>>[
      {
        'item_name': 'Exercise Book',
        'item_code': 'STN-001',
        'unit': 'piece',
        'quantity_requested': 12,
        'quantity_approved': 10,
        'quantity_issued': 4,
        'note': 'Blue covers',
      },
    ];

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RequisitionDetailSheet(row: row, lines: lines),
        ),
      ),
    );

    expect(find.text('REQ-2026-0007'), findsOneWidget);
    expect(find.text('Ready to issue'), findsOneWidget);
    expect(find.textContaining('Alice Mukamana'), findsOneWidget);
    expect(find.textContaining('Bob Nkurunziza'), findsOneWidget);
    expect(find.textContaining('Sciences'), findsOneWidget);
    expect(find.textContaining('Practical books'), findsOneWidget);
    expect(find.text('Exercise Book'), findsOneWidget);
    expect(find.textContaining('requested 12'), findsOneWidget);
    expect(find.textContaining('approved 10'), findsOneWidget);
    expect(find.textContaining('issued 4'), findsOneWidget);
    expect(find.textContaining('Blue covers'), findsOneWidget);
  });

  testWidgets('the approval chain shows who signed and who is waiting', (
    tester,
  ) async {
    const row = <String, Object?>{
      'id': 'req_2',
      'code': 'REQ-2026-AB12-0002',
      'status': 'submitted',
      'department': 'Science',
      'requester_name': 'Alice Mukamana',
      'requested_at': '2026-04-01T10:00:00Z',
    };
    const approvals = <Map<String, Object?>>[
      {
        'approver_id': 'u_a',
        'approver_name': 'Approver A',
        'decision': 'approved',
        'decided_at': '2026-04-01T11:00:00Z',
        'superseded': 0,
        'sync_state': 'pending',
      },
      {
        'approver_id': 'u_b',
        'approver_name': 'Approver B',
        'decision': 'rejected',
        'comment': 'Too many',
        'decided_at': '2026-04-01T12:00:00Z',
        'superseded': 0,
        'sync_state': 'synced',
      },
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RequisitionDetailSheet(
            row: row,
            lines: const [],
            approverIds: const ['u_a', 'u_b', 'u_c'],
            approverNames: const {
              'u_a': 'Approver A',
              'u_b': 'Approver B',
              'u_c': 'Approver C',
            },
            approvals: approvals,
            actions: [
              FilledButton(onPressed: () {}, child: const Text('Approve')),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Pending approval'), findsOneWidget);
    expect(find.textContaining('Approved'), findsWidgets);
    expect(find.textContaining('not synced yet'), findsOneWidget);
    expect(find.textContaining('Too many'), findsOneWidget);
    expect(find.textContaining('Waiting'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
  });
}
