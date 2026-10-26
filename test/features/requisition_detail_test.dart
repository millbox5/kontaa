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
}
