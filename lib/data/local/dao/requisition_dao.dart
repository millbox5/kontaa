import '../../../domain/enums.dart';
import '../../../domain/models/requisition.dart';
import 'base_dao.dart';

/// Requisitions and their lines.
///
/// Header and lines are saved together in one transaction: a requisition with
/// no lines, or lines with no header, would break both the UI and the server's
/// foreign keys.
class RequisitionDao extends BaseDao<Requisition> {
  RequisitionDao(
    super.db,
    super.outbox, {
    RequisitionLineDao? lineDao,
    RequisitionApprovalDao? approvalDao,
  }) : lines = lineDao ?? RequisitionLineDao(db, outbox),
       approvals = approvalDao ?? RequisitionApprovalDao(db, outbox),
       super(table: 'requisitions', syncPriority: 3);

  final RequisitionLineDao lines;

  /// One row per approver decision.
  final RequisitionApprovalDao approvals;

  @override
  Requisition fromMap(Map<String, Object?> map) => Requisition.fromMap(map);

  @override
  Map<String, Object?> toMap(Requisition entity) => entity.toMap();

  /// Saves the header and every line, coalescing edits to each line's queue
  /// entry so the server receives the final state once.
  Future<void> saveWithLines(Requisition requisition) async {
    final handle = await db.database;
    await handle.transaction((txn) async {
      await save(requisition, executor: txn);
      for (final line in requisition.lines) {
        await lines.save(line, executor: txn);
      }
    });
  }

  /// Loads a requisition with its lines attached.
  Future<Requisition?> withLines(String id) async {
    final header = await findById(id);
    if (header == null) return null;
    return header.copyWith(lines: await _linesFor(id));
  }

  Future<List<RequisitionLine>> _linesFor(String requisitionId) async =>
      (await lineDetails(requisitionId)).map(RequisitionLine.fromMap).toList();

  /// Lines joined to their item, so the detail sheet can show names and units.
  Future<List<Map<String, Object?>>> lineDetails(String requisitionId) => raw(
    '''
    SELECT l.*, i.name AS item_name, i.code AS item_code, i.unit AS unit
    FROM requisition_lines l
    LEFT JOIN items i ON i.id = l.item_id
    WHERE l.requisition_id = ? AND l.deleted_at IS NULL
    ORDER BY i.name ASC
    ''',
    [requisitionId],
  );

  /// Requisitions with their requester name, newest first.
  Future<List<Map<String, Object?>>> listDetailed({
    RequisitionStatus? status,
    String? requestedBy,
    String? department,
    String? search,
    int limit = 100,
  }) {
    final clauses = <String>['r.deleted_at IS NULL'];
    final args = <Object?>[];

    if (status != null) {
      clauses.add('r.status = ?');
      args.add(status.storageKey);
    }
    if (requestedBy != null) {
      clauses.add('r.requested_by = ?');
      args.add(requestedBy);
    }
    if (department != null && department.trim().isNotEmpty) {
      clauses.add('r.department = ?');
      args.add(department);
    }
    if (search != null && search.trim().isNotEmpty) {
      clauses.add('(r.code LIKE ? OR r.department LIKE ? OR r.purpose LIKE ?)');
      final pattern = '%${search.trim()}%';
      args
        ..add(pattern)
        ..add(pattern)
        ..add(pattern);
    }
    args.add(limit);

    return raw('''
      SELECT
        r.*,
        u.full_name AS requester_name,
        a.full_name AS approver_name,
        (SELECT COUNT(*) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS line_count,
        (SELECT IFNULL(SUM(l.quantity_requested), 0) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS total_requested,
        (SELECT IFNULL(SUM(l.quantity_issued), 0) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS total_issued
      FROM requisitions r
      LEFT JOIN users u ON u.id = r.requested_by
      LEFT JOIN users a ON a.id = r.approved_by
      WHERE ${clauses.join(' AND ')}
      ORDER BY r.requested_at DESC
      LIMIT ?
      ''', args);
  }

  /// Rows for one tab of the requisitions board.
  ///
  /// * [waitingOn]: submitted requests this user must still sign (as an
  ///   assigned approver, or any old-style request when [legacyApprover]).
  /// * [readyOnly]: approved requests with something left to issue.
  /// * [requestedBy]: one person's own requests.
  ///
  /// Each row carries the approval progress so the list can show "1 of 2".
  Future<List<Map<String, Object?>>> board({
    String? waitingOn,
    bool legacyApprover = false,
    bool readyOnly = false,
    String? requestedBy,
    String? search,
    int limit = 1000,
  }) {
    final clauses = <String>['r.deleted_at IS NULL'];
    final args = <Object?>[];
    if (waitingOn != null) {
      clauses.add(
        "r.status = 'submitted' AND ("
        "(r.approver_ids LIKE ? AND NOT EXISTS (SELECT 1 FROM "
        'requisition_approvals a WHERE a.requisition_id = r.id AND '
        'a.approver_id = ? AND a.deleted_at IS NULL))'
        "${legacyApprover ? " OR r.approver_ids = '[]'" : ''})",
      );
      args
        ..add('%"$waitingOn"%')
        ..add(waitingOn);
    }
    if (readyOnly) clauses.add("r.status = 'approved'");
    if (requestedBy != null) {
      clauses.add('r.requested_by = ?');
      args.add(requestedBy);
    }
    if (search != null && search.trim().isNotEmpty) {
      clauses.add(
        '(r.code LIKE ? OR r.department LIKE ? OR r.purpose LIKE ? '
        'OR u.full_name LIKE ?)',
      );
      final pattern = '%${search.trim()}%';
      args.addAll([pattern, pattern, pattern, pattern]);
    }
    args.add(limit);
    return raw('''
      SELECT
        r.*,
        u.full_name AS requester_name,
        a.full_name AS approver_name,
        (SELECT COUNT(*) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS line_count,
        (SELECT IFNULL(SUM(l.quantity_requested), 0) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS total_requested,
        (SELECT IFNULL(SUM(l.quantity_issued), 0) FROM requisition_lines l
           WHERE l.requisition_id = r.id AND l.deleted_at IS NULL) AS total_issued,
        (SELECT COUNT(DISTINCT ap.approver_id) FROM requisition_approvals ap
           WHERE ap.requisition_id = r.id AND ap.deleted_at IS NULL
             AND ap.decision = 'approved' AND ap.superseded = 0) AS approvals_given
      FROM requisitions r
      LEFT JOIN users u ON u.id = r.requested_by
      LEFT JOIN users a ON a.id = r.approved_by
      WHERE ${clauses.join(' AND ')}
      ORDER BY r.requested_at DESC
      LIMIT ?
      ''', args);
  }

  Future<List<Requisition>> openForRequester(String userId) => findAll(
    where: "requested_by = ? AND status IN ('draft', 'submitted', 'approved')",
    whereArgs: [userId],
    orderBy: 'requested_at DESC',
  );

  Future<List<Requisition>> awaitingApproval() =>
      findAll(where: "status = 'submitted'", orderBy: 'requested_at ASC');

  /// Counts per status, used by the requisition board.
  Future<Map<RequisitionStatus, int>> countsByStatus() async {
    final rows = await raw('''
      SELECT status, COUNT(*) AS total FROM requisitions
      WHERE deleted_at IS NULL GROUP BY status
      ''');
    return {
      for (final row in rows)
        RequisitionStatus.fromStorage(row['status']! as String):
            (row['total'] as num?)?.toInt() ?? 0,
    };
  }

  // ------------------------------------------------------------- transitions

  /// draft -> submitted.
  Future<Requisition> submit(String id) async {
    final requisition = await withLines(id);
    if (requisition == null) {
      throw StateError('Requisition $id does not exist');
    }
    if (!requisition.canSubmit) {
      throw StateError(
        'Only a draft with at least one line can be submitted '
        '(status: ${requisition.status.label}, lines: ${requisition.lines.length})',
      );
    }
    final updated = requisition.copyWith(
      status: RequisitionStatus.submitted,
      updatedAt: DateTime.now().toUtc(),
    );
    await saveWithLines(updated);
    return updated;
  }

  /// submitted -> approved. Approving without explicit quantities approves the
  /// full requested amount.
  Future<Requisition> approve(
    String id, {
    required String approvedBy,
    Map<String, int> approvedQuantities = const {},
  }) async {
    final requisition = await withLines(id);
    if (requisition == null) {
      throw StateError('Requisition $id does not exist');
    }
    if (!requisition.canApprove) {
      throw StateError(
        'Only a submitted requisition can be approved '
        '(status: ${requisition.status.label})',
      );
    }

    final now = DateTime.now().toUtc();
    final lines = linesWithApprovals(requisition, approvedQuantities);
    final updated = requisition.copyWith(
      status: RequisitionStatus.approved,
      approvedBy: approvedBy,
      approvedAt: now,
      lines: lines,
      updatedAt: now,
    );
    await saveWithLines(updated);
    return updated;
  }

  /// Computes approved quantities, defaulting to the requested amount and
  /// never allowing more than was asked for.
  List<RequisitionLine> linesWithApprovals(
    Requisition requisition,
    Map<String, int> approvedQuantities,
  ) => [
    for (final line in requisition.lines)
      line.copyWith(
        quantityApproved:
            ((approvedQuantities[line.id] ?? line.quantityRequested).clamp(
              0,
              line.quantityRequested,
            )),
      ),
  ];

  /// submitted -> rejected.
  Future<Requisition> reject(
    String id, {
    required String rejectedBy,
    String reason = '',
  }) async {
    final requisition = await withLines(id);
    if (requisition == null) {
      throw StateError('Requisition $id does not exist');
    }
    if (requisition.status != RequisitionStatus.submitted) {
      throw StateError('Only a submitted requisition can be rejected');
    }
    final now = DateTime.now().toUtc();
    final updated = requisition.copyWith(
      status: RequisitionStatus.rejected,
      approvedBy: rejectedBy,
      approvedAt: now,
      rejectionReason: reason,
      updatedAt: now,
    );
    await saveWithLines(updated);
    return updated;
  }

  /// draft -> cancelled, or submitted -> cancelled while still unapproved.
  Future<Requisition> cancel(String id) async {
    final requisition = await withLines(id);
    if (requisition == null) {
      throw StateError('Requisition $id does not exist');
    }
    if (requisition.status.isFinal) {
      throw StateError(
        'A ${requisition.status.label} requisition cannot be cancelled',
      );
    }
    final updated = requisition.copyWith(
      status: RequisitionStatus.cancelled,
      updatedAt: DateTime.now().toUtc(),
    );
    await saveWithLines(updated);
    return updated;
  }

  /// Records how much of a line has been issued.
  ///
  /// Called by the store service after each movement, and flips the requisition
  /// to `fulfilled` once nothing is outstanding.
  Future<void> recordIssued(
    String requisitionId,
    String lineId,
    int quantity, {
    required String issuedBy,
  }) async {
    final requisition = await withLines(requisitionId);
    if (requisition == null) return;

    final now = DateTime.now().toUtc();
    final lines = [
      for (final line in requisition.lines)
        if (line.id == lineId)
          line.copyWith(
            quantityIssued: line.quantityIssued + quantity,
            updatedAt: now,
          )
        else
          line,
    ];

    final fullyIssued = lines.every(
      (line) => line.quantityIssued >= line.quantityApproved,
    );

    final updated = requisition.copyWith(
      lines: lines,
      status: fullyIssued ? RequisitionStatus.fulfilled : requisition.status,
      fulfilledAt: fullyIssued ? now : requisition.fulfilledAt,
      fulfilledBy: fullyIssued ? issuedBy : requisition.fulfilledBy,
      updatedAt: now,
    );
    await saveWithLines(updated);
  }

  /// Next free requisition number, e.g. `REQ-2026-A3F9-0014`.
  ///
  /// The sequence is per calendar year so numbering restarts each January.
  /// The middle part comes from this installation: staff raise requests on
  /// many machines while offline, and two machines minting the same number
  /// would make sync treat two different requests as one.
  Future<String> nextCode() async {
    final year = DateTime.now().year;
    final device = await _deviceTag();
    final prefix = device.isEmpty ? 'REQ-$year-' : 'REQ-$year-$device-';
    final result = await raw(
      'SELECT code FROM requisitions WHERE code LIKE ? ORDER BY code DESC LIMIT 1',
      ['$prefix%'],
    );
    var next = 1;
    if (result.isNotEmpty) {
      final digits = (result.single['code'] as String).split('-').last;
      next = (int.tryParse(digits) ?? 0) + 1;
    }
    return '$prefix${next.toString().padLeft(4, '0')}';
  }

  Future<String> _deviceTag() async {
    try {
      final rows = await raw('SELECT install_id FROM install LIMIT 1');
      if (rows.isEmpty) return '';
      final id = rows.single['install_id']?.toString() ?? '';
      final clean = id.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
      return clean.length < 4 ? clean : clean.substring(0, 4);
    } on Object {
      return '';
    }
  }
}

/// Individual requisition lines.
class RequisitionLineDao extends BaseDao<RequisitionLine> {
  RequisitionLineDao(super.db, super.outbox)
    : super(table: 'requisition_lines', syncPriority: 3);

  @override
  RequisitionLine fromMap(Map<String, Object?> map) =>
      RequisitionLine.fromMap(map);

  @override
  Map<String, Object?> toMap(RequisitionLine entity) => entity.toMap();

  @override
  int priorityFor(RequisitionLine entity) =>
      entity.quantityIssued > 0 ? 6 : syncPriority;

  /// Updates a line's approved quantity without going through the header.
  Future<void> setApproved(String lineId, int quantity) async {
    final line = await findById(lineId);
    if (line == null) return;
    await save(
      line.copyWith(
        quantityApproved: quantity.clamp(0, line.quantityRequested),
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<List<RequisitionLine>> forRequisition(String requisitionId) => findAll(
    where: 'requisition_id = ?',
    whereArgs: [requisitionId],
    orderBy: 'created_at ASC',
  );
}

/// Approver decisions on requisitions.
class RequisitionApprovalDao extends BaseDao<RequisitionApproval> {
  RequisitionApprovalDao(super.db, super.outbox)
    : super(table: 'requisition_approvals', syncPriority: 4);

  @override
  RequisitionApproval fromMap(Map<String, Object?> map) =>
      RequisitionApproval.fromMap(map);

  @override
  Map<String, Object?> toMap(RequisitionApproval entity) => entity.toMap();

  Future<List<RequisitionApproval>> forRequisition(String requisitionId) =>
      findAll(
        where: 'requisition_id = ?',
        whereArgs: [requisitionId],
        orderBy: 'decided_at ASC',
      );

  /// Decisions with the approver's name, for the approval chain.
  Future<List<Map<String, Object?>>> detailed(String requisitionId) => raw(
    '''
    SELECT a.*, IFNULL(u.full_name, '') AS approver_name
    FROM requisition_approvals a
    LEFT JOIN users u ON u.id = a.approver_id
    WHERE a.requisition_id = ? AND a.deleted_at IS NULL
    ORDER BY a.decided_at ASC
    ''',
    [requisitionId],
  );
}
