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
          (SELECT COUNT(*) FROM department_approvers a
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

    final current = await approvers.forDepartment(departmentId);
    final now = DateTime.now().toUtc();
    final handle = await db.database;
    await handle.transaction((txn) async {
      for (final row in current) {
        if (!unique.contains(row.userId)) {
          await approvers.softDelete(row.id, executor: txn);
        }
      }
      for (final (index, userId) in unique.indexed) {
        final existing = current.where((row) => row.userId == userId);
        final id = DepartmentApprover.idFor(departmentId, userId);
        final place = places[userId];
        final signLabel =
            place?.signLabel.trim() ??
            (existing.isEmpty ? '' : existing.first.signLabel);
        final title =
            place?.title.trim() ??
            (existing.isEmpty ? '' : existing.first.title);
        if (existing.isNotEmpty &&
            existing.first.position == index &&
            existing.first.signLabel == signLabel &&
            existing.first.title == title) {
          continue;
        }
        await approvers.save(
          DepartmentApprover(
            id: id,
            departmentId: departmentId,
            userId: userId,
            position: index,
            assignedBy: assignedBy,
            signLabel: signLabel,
            title: title,
            createdAt: existing.isEmpty ? now : existing.first.createdAt,
            updatedAt: now,
            remoteId: existing.isEmpty ? null : existing.first.remoteId,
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

  Future<List<DepartmentApprover>> forDepartment(String departmentId) =>
      findAll(
        where: 'department_id = ?',
        whereArgs: [departmentId],
        orderBy: 'position ASC, created_at ASC',
      );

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
      'SELECT department_id FROM department_approvers '
      'WHERE user_id = ? AND deleted_at IS NULL',
      [userId],
    );
    return [for (final row in rows) row['department_id'].toString()];
  }
}
