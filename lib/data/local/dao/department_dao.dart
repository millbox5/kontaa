import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../domain/models/department.dart';
import 'base_dao.dart';

/// Where a signer appears on the printed requisition form.
class ApproverPlace {
  const ApproverPlace({this.signLabel = '', this.title = ''});

  /// "Verified by", "Approved by", "Checked by"...
  final String signLabel;

  /// "Head of Department/Sector", "Logistics officer"...
  final String title;
}

/// Departments and the people who approve their requests.
class DepartmentDao extends BaseDao<Department> {
  DepartmentDao(super.db, super.outbox, {DepartmentApproverDao? approverDao})
    : approvers = approverDao ?? DepartmentApproverDao(db, outbox),
      super(table: 'departments', syncPriority: 0);

  final DepartmentApproverDao approvers;

  @override
  Department fromMap(Map<String, Object?> map) => Department.fromMap(map);

  @override
  Map<String, Object?> toMap(Department entity) => entity.toMap();

  Future<List<Department>> active() =>
      findAll(where: 'is_active = 1', orderBy: 'name ASC');

  /// Departments with their approver and item counts, for the admin list.
  Future<List<Map<String, Object?>>> overview() => raw('''
        SELECT d.*,
          (SELECT COUNT(DISTINCT a.user_id) FROM department_approvers a
             WHERE a.department_id = d.id AND a.deleted_at IS NULL) AS approver_count,
          (SELECT COUNT(*) FROM items i
             WHERE i.department_id = d.id AND i.deleted_at IS NULL) AS item_count
        FROM departments d
        WHERE d.deleted_at IS NULL
        ORDER BY d.name ASC
      ''');

  /// Next free department code, e.g. `DEP-004`.
  Future<String> nextCode() async {
    final result = await raw(
      "SELECT code FROM departments WHERE code LIKE 'DEP-%' "
      'ORDER BY code DESC LIMIT 1',
    );
    var next = 1;
    if (result.isNotEmpty) {
      final digits = (result.single['code'] as String).split('-').last;
      next = (int.tryParse(digits) ?? 0) + 1;
    }
    return 'DEP-${next.toString().padLeft(3, '0')}';
  }

  /// Approver user ids for a department, in chain order.
  Future<List<String>> approverIds(String departmentId) async {
    final rows = await approvers.forDepartment(departmentId);
    return [for (final row in rows) row.userId];
  }

  /// Replaces a department's approvers with [userIds], in that order.
  ///
  /// [places] says where each person signs on the paper form, keyed by user
  /// id. People no longer on the list are soft-deleted rather than removed, so
  /// the change syncs to every machine.
  Future<void> setApprovers(
    String departmentId,
    List<String> userIds, {
    required String assignedBy,
    Map<String, ApproverPlace> places = const {},
  }) async {
    final department = await findById(departmentId);
    if (department == null) {
      throw StateError('Department $departmentId does not exist');
    }
    final unique = <String>{
      for (final id in userIds)
        if (id.isNotEmpty) id,
    }.toList();
    if (unique.length > department.maxApprovers) {
      throw ArgumentError(
        'A department can have at most ${department.maxApprovers} approvers.',
      );
    }

    final now = DateTime.now().toUtc();
    final handle = await db.database;
    await handle.transaction((txn) async {
      final current = <String, DepartmentApprover>{};
      final rows = await txn.query(
        approvers.table,
        where: 'department_id = ? AND deleted_at IS NULL',
        whereArgs: [departmentId],
        orderBy: 'position ASC, created_at ASC',
      );
      for (final map in rows) {
        final row = approvers.fromMap(map);
        // An approver's id is built from the department and the person, but
        // the server only keeps 64 characters of it, so pulls parked a
        // second, truncated copy of the same row beside the real one. Every
        // count then included both. Keep one row per person, preferring the
        // full id.
        final canonical = DepartmentApprover.idFor(departmentId, row.userId);
        final kept = current[row.userId];
        if (kept == null) {
          current[row.userId] = row;
        } else if (row.id == canonical && kept.id != canonical) {
          current[row.userId] = row;
          await approvers.deleteLocally(kept.id, executor: txn);
        } else {
          await approvers.deleteLocally(row.id, executor: txn);
        }
      }
      for (final row in current.values) {
        if (!unique.contains(row.userId)) {
          await approvers.softDelete(row.id, executor: txn);
        }
      }
      for (final (index, userId) in unique.indexed) {
        final existing = current[userId];
        final place = places[userId];
        final signLabel = place?.signLabel.trim() ?? existing?.signLabel ?? '';
        final title = place?.title.trim() ?? existing?.title ?? '';
        if (existing != null &&
            existing.id == DepartmentApprover.idFor(departmentId, userId) &&
            existing.position == index &&
            existing.signLabel == signLabel &&
            existing.title == title) {
          continue;
        }
        await approvers.save(
          DepartmentApprover(
            id: existing?.id ?? DepartmentApprover.idFor(departmentId, userId),
            departmentId: departmentId,
            userId: userId,
            position: index,
            assignedBy: assignedBy,
            signLabel: signLabel,
            title: title,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
            remoteId: existing?.remoteId,
          ),
          executor: txn,
        );
      }
    });
  }
}

/// Rows linking a department to one of its approvers.
class DepartmentApproverDao extends BaseDao<DepartmentApprover> {
  DepartmentApproverDao(super.db, super.outbox)
    : super(table: 'department_approvers', syncPriority: 2);

  @override
  DepartmentApprover fromMap(Map<String, Object?> map) =>
      DepartmentApprover.fromMap(map);

  @override
  Map<String, Object?> toMap(DepartmentApprover entity) => entity.toMap();

  Future<List<DepartmentApprover>> forDepartment(String departmentId) async {
    final rows = await findAll(
      where: 'department_id = ?',
      whereArgs: [departmentId],
      orderBy: 'position ASC, created_at ASC',
    );
    // A copy pulled from the server carries the server's truncated id (see
    // [applyRemote]). Reading one entry per person keeps the editor and the
    // approval chain from seeing the same approver twice.
    final byUser = <String, DepartmentApprover>{};
    for (final row in rows) {
      final canonical = DepartmentApprover.idFor(departmentId, row.userId);
      final kept = byUser[row.userId];
      if (kept == null || (row.id == canonical && kept.id != canonical)) {
        byUser[row.userId] = row;
      }
    }
    return byUser.values.toList();
  }

  /// Removes a row on this device only, without queueing anything.
  ///
  /// Used for local copies of an approver that share one server record: a
  /// queued delete would erase that record on every other machine.
  Future<void> deleteLocally(String id, {DatabaseExecutor? executor}) async {
    final exec = executor ?? await db.database;
    await exec.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  /// Pulls one row onto the row this device already has for that person.
  ///
  /// An approver id is `dap_<department>_<user>` (77 characters) while the
  /// server stores client ids in 64, so the copy that comes back has a
  /// truncated id. Written as-is it would add a second row for the same
  /// person, and every count and the approval chain would show both. Match
  /// by department and person instead, then drop any other local copies.
  @override
  Future<void> applyRemote(
    Map<String, Object?> row, {
    DatabaseExecutor? executor,
  }) async {
    final departmentId = row['department_id'];
    final userId = row['user_id'];
    if (departmentId is! String ||
        userId is! String ||
        departmentId.isEmpty ||
        userId.isEmpty) {
      await super.applyRemote(row, executor: executor);
      return;
    }

    final exec = executor ?? await db.database;
    final local = await exec.query(
      table,
      columns: const ['id'],
      where: 'department_id = ? AND user_id = ?',
      whereArgs: [departmentId, userId],
      orderBy: 'created_at ASC',
    );
    final canonical = DepartmentApprover.idFor(departmentId, userId);
    final keep = local.isEmpty || local.any((row) => row['id'] == canonical)
        ? canonical
        : local.first['id'] as String;

    await super.applyRemote({...row, 'id': keep}, executor: executor);
    for (final existing in local) {
      final id = existing['id'];
      if (id is String && id != keep) await deleteLocally(id, executor: exec);
    }
  }

  /// Approvers with their names, for the department editor and the chain.
  Future<List<Map<String, Object?>>> detailed(String departmentId) => raw(
    '''
    SELECT a.*, IFNULL(u.full_name, '') AS full_name,
      IFNULL(u.username, '') AS username, IFNULL(u.email, '') AS email
    FROM department_approvers a
    LEFT JOIN users u ON u.id = a.user_id
    WHERE a.department_id = ? AND a.deleted_at IS NULL
    ORDER BY a.position ASC
    ''',
    [departmentId],
  );

  /// Departments a user signs for.
  Future<List<String>> departmentsFor(String userId) async {
    final rows = await raw(
      'SELECT DISTINCT department_id FROM department_approvers '
      'WHERE user_id = ? AND deleted_at IS NULL',
      [userId],
    );
    return [for (final row in rows) row['department_id'].toString()];
  }
}
