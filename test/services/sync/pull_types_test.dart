import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/sync_api.dart';

import '../../support/fake_transport.dart';
import '../../support/test_context.dart';

/// The server speaks JSON: booleans are `true`/`false`, a role's permissions are
/// a list, and an unset relation is `""`. SQLite stores none of those as-is, so
/// each pulled row must be brought to the local column types — otherwise it is
/// held back forever and a new device never sees the school's staff, roles or
/// stock adjustments.
void main() {
  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  Future<void> pull(Map<String, List<Map<String, Object?>>> records) async {
    final transport = FakeTransport()
      ..pullPages.add(PullPage(records: records, cursor: 'c1'));
    await ctx.engine(transport).run();
  }

  test(
    'a role with a list of permissions and a boolean flag applies',
    () async {
      await pull({
        'roles': [
          {
            'id': 'role_normal_staff',
            'code': 'normal_staff',
            'name': 'Normal Staff',
            'description': 'Raises requisitions.',
            'permissions': ['requisitions.create', 'reports.view'],
            'is_system': true,
            'deleted_at': null,
            'created_at': '2026-10-26 08:55:03.614Z',
            'updated_at': '2099-10-26 08:55:03.614Z',
          },
        ],
      });

      final role = await ctx.roles.findById('role_normal_staff');
      expect(role?.permissions, {'requisitions.create', 'reports.view'});
      expect(role?.isSystem, isTrue);
    },
  );

  test('a user with boolean flags applies', () async {
    await pull({
      'users': [
        {
          'id': 'u_joshua',
          'username': 'joshua',
          'full_name': 'Mugisha Joshua',
          'email': 'joshua@example.rw',
          'phone': '',
          'role_id': 'role_viewer',
          'is_active': true,
          'must_change_password': false,
          'job_title': '',
          'department': '',
          'signature': null,
          'last_login_at': '',
          'deleted_at': null,
          'created_at': '2026-10-25 14:45:49.689Z',
          'updated_at': '2026-10-25 14:46:14.004Z',
        },
      ],
    });

    final user = await ctx.users.findById('u_joshua');
    expect(user?.fullName, 'Mugisha Joshua');
    expect(user?.isActive, isTrue);
  });

  test('a movement with empty relations applies', () async {
    final setup = await ctx.givenStoreAndItem();
    await pull({
      'stock_movements': [
        {
          'id': 'mv_server_adjustment',
          'type': 'adjustment',
          'item_id': setup.item.id,
          'store_id': setup.store.id,
          'quantity': 500,
          'unit_cost': 1000,
          'reference': 'ADJ-452477',
          'created_by': 'dt6iubtr6tqummn',
          'note': 'Stock adjusted from 0 to 500',
          'supplier_id': '',
          'destination_store_id': '',
          'requisition_id': '',
          'approved_by': '',
          'approved_at': '',
          'lot_number': '',
          'document_path': '',
          'occurred_at': '2026-10-24 16:47:32.477Z',
          'deleted_at': null,
          'created_at': '2026-10-24 16:47:32.477Z',
          'updated_at': '2026-10-24 16:47:32.477Z',
        },
      ],
    });

    final movement = await ctx.movements.findById('mv_server_adjustment');
    expect(movement?.quantity, 500);
    expect(movement?.supplierId, isNull);
  });
}
