import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t = DateTime.utc(2026, 1, 1);
const _departmentId = '47b2a611-01ca-4c32-9384-ffc51b87a45a';
const _u1 = '64208e64-eea9-4fb3-91e5-56ba88e7510a';
const _u2 = '97d40ce6-c59d-4619-84b9-f43d1d82e1d6';
const _u3 = 'd17e72cc-277e-4d38-90b4-b20b73e79e25';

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
    await data.departments.setApprovers(_departmentId, [
      _u1,
      _u2,
      _u3,
    ], assignedBy: 'admin');
  });

  tearDown(() => data.close());

  Future<int> approverCount() async =>
      ((await data.departments.overview()).single['approver_count'] as num)
          .toInt();

  Future<void> insertTruncatedCopy(String userId) async {
    final handle = await data.db.database;
    // What PocketBase's 64-character client id column stores.
    final truncated = DepartmentApprover.idFor(
      _departmentId,
      userId,
    ).substring(0, 64);
    await handle.insert('department_approvers', {
      'id': truncated,
      'department_id': _departmentId,
      'user_id': userId,
      'position': 0,
      'assigned_by': 'admin',
      'created_at': _t.toIso8601String(),
      'updated_at': _t.toIso8601String(),
    });
  }

  test('removing an approver lowers the count', () async {
    expect(await approverCount(), 3);

    await data.departments.setApprovers(_departmentId, [
      _u1,
      _u3,
    ], assignedBy: 'admin');

    expect(await approverCount(), 2);
    expect(await data.departments.approverIds(_departmentId), [_u1, _u3]);
  });

  test(
    'a pulled copy with the server\'s truncated id is not counted twice',
    () async {
      final full = DepartmentApprover.idFor(_departmentId, _u1);
      expect(full.length, greaterThan(64));
      final pulled = {
        'id': full.substring(0, 64),
        'department_id': _departmentId,
        'user_id': _u1,
        'position': 0,
        'assigned_by': 'admin',
        'sign_label': 'Verified by',
        'title': 'Head of Department/Sector',
        'created_at': _t.toIso8601String(),
        'updated_at': _t.toIso8601String(),
        'deleted_at': null,
      };

      await data.departments.approvers.applyRemote(pulled);
      await data.departments.approvers.applyRemote(pulled);

      expect(await approverCount(), 3);
      expect(await data.departments.approverIds(_departmentId), [
        _u1,
        _u2,
        _u3,
      ]);
    },
  );

  test('a duplicate left by an older build is hidden and cleaned up', () async {
    await insertTruncatedCopy(_u1);

    expect(await approverCount(), 3);
    expect(await data.departments.approverIds(_departmentId), [_u1, _u2, _u3]);

    await data.departments.setApprovers(_departmentId, [
      _u1,
      _u2,
      _u3,
    ], assignedBy: 'admin');

    final handle = await data.db.database;
    final rows = await handle.query(
      'department_approvers',
      columns: ['id'],
      where: 'user_id = ? AND deleted_at IS NULL',
      whereArgs: [_u1],
    );
    expect(rows, hasLength(1));
    expect(rows.single['id'], DepartmentApprover.idFor(_departmentId, _u1));
    expect(await approverCount(), 3);
  });

  test('a kept approver with only a pulled row is updated in place', () async {
    final handle = await data.db.database;
    await handle.delete(
      'department_approvers',
      where: 'user_id = ?',
      whereArgs: [_u3],
    );
    await insertTruncatedCopy(_u3);

    await data.departments.setApprovers(_departmentId, [
      _u1,
      _u2,
      _u3,
    ], assignedBy: 'admin');

    expect(await approverCount(), 3);
    final rows = await handle.query(
      'department_approvers',
      columns: ['id'],
      where: 'user_id = ? AND deleted_at IS NULL',
      whereArgs: [_u3],
    );
    expect(rows, hasLength(1));
  });
}
