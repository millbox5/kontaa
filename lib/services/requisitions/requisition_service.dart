import '../../data/local/app_data.dart';
import '../../domain/enums.dart';
import '../../domain/models/movement.dart';
import '../../domain/models/requisition.dart';
import '../../domain/requisition_workflow.dart';

/// One item someone asks for.
class RequestedLine {
  const RequestedLine({
    required this.itemId,
    required this.quantity,
    this.note = '',
  });

  final String itemId;
  final int quantity;
  final String note;
}

/// A refusal with a message the user can act on.
class RequisitionException implements Exception {
  const RequisitionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The requisition workflow on this device: raise, approve, reject, issue.
///
/// Every step writes locally first and syncs later, so all of it works
/// offline. Approvals are one row per approver; the status that follows from
/// them is worked out here for display and by the server for everyone.
class RequisitionService {
  RequisitionService(this.data);

  final AppData data;

  // ------------------------------------------------------------------ raise

  /// Raises and submits a request. Items owned by different departments go
  /// to different approvers, so one request is made per department.
  Future<List<Requisition>> raise({
    required String requesterId,
    required List<RequestedLine> lines,
    String purpose = '',
    String requesterDepartment = '',
  }) async {
    final wanted = [
      for (final line in lines)
        if (line.quantity > 0) line,
    ];
    if (wanted.isEmpty) {
      throw const RequisitionException('Add at least one item.');
    }

    final byDepartment = <String, List<RequestedLine>>{};
    for (final line in wanted) {
      final item = await data.items.findById(line.itemId);
      if (item == null) {
        throw const RequisitionException('One of the items no longer exists.');
      }
      byDepartment.putIfAbsent(item.departmentId ?? '', () => []).add(line);
    }

    final store = await data.ensureDefaultStore();
    final created = <Requisition>[];
    for (final entry in byDepartment.entries) {
      final department = entry.key.isEmpty
          ? null
          : await data.departments.findById(entry.key);
      final approvers = department == null
          ? const <String>[]
          : await data.departments.approverIds(department.id);
      final now = DateTime.now().toUtc();
      final id = data.newId();
      final requisition = Requisition(
        id: id,
        code: await data.requisitions.nextCode(),
        department: department?.name ?? requesterDepartment,
        departmentId: department?.id,
        requestedBy: requesterId,
        requestedAt: now,
        purpose: purpose,
        storeId: store.id,
        approverIds: approvers,
        approvalsRequired: department?.approvalsRequired ?? 0,
        lines: [
          for (final line in entry.value)
            RequisitionLine(
              id: data.newId(),
              requisitionId: id,
              itemId: line.itemId,
              quantityRequested: line.quantity,
              note: line.note,
              createdAt: now,
              updatedAt: now,
            ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await data.requisitions.saveWithLines(requisition);
      created.add(await data.requisitions.submit(id));
    }
    await scanNotifications(requesterId, const {});
    return created;
  }

  // ----------------------------------------------------------------- decide

  /// Records one person's decision.
  ///
  /// [lineQuantities] lets an approver agree to less than was asked for.
  /// An override (admin) approves the whole request at once.
  Future<Requisition> decide({
    required String requisitionId,
    required String userId,
    required ApprovalDecision decision,
    String comment = '',
    Map<String, int> lineQuantities = const {},
    required bool canOverride,
    required bool canApproveLegacy,
  }) async {
    final requisition = await data.requisitions.withLines(requisitionId);
    if (requisition == null) {
      throw const RequisitionException('This request no longer exists.');
    }
    if (decision == ApprovalDecision.override && !canOverride) {
      throw const RequisitionException(
        'Only an administrator can approve for everyone.',
      );
    }
    if (!RequisitionWorkflow.canDecide(
      requisition,
      userId: userId,
      canOverride: canOverride,
      canApproveLegacy: canApproveLegacy,
    )) {
      throw const RequisitionException('You cannot decide on this request.');
    }
    if (decision == ApprovalDecision.rejected && comment.trim().isEmpty) {
      throw const RequisitionException('Say why the request is rejected.');
    }

    // Requests made before departments existed keep the one-step flow.
    if (!requisition.usesApprovalChain) {
      final updated = decision == ApprovalDecision.rejected
          ? await data.requisitions.reject(
              requisitionId,
              rejectedBy: userId,
              reason: comment.trim(),
            )
          : await data.requisitions.approve(
              requisitionId,
              approvedBy: userId,
              approvedQuantities: lineQuantities,
            );
      await scanNotifications(userId, const {});
      return updated;
    }

    final now = DateTime.now().toUtc();
    final id = RequisitionApproval.idFor(requisitionId, userId);
    final existing = await data.requisitions.approvals.findById(
      id,
      includeDeleted: true,
    );
    await data.requisitions.approvals.save(
      RequisitionApproval(
        id: id,
        requisitionId: requisitionId,
        approverId: userId,
        decision: decision,
        decidedAt: now,
        comment: comment.trim(),
        lineQuantities: {
          for (final line in requisition.lines)
            if (lineQuantities.containsKey(line.id))
              line.id: lineQuantities[line.id]!.clamp(
                0,
                line.quantityRequested,
              ),
        },
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        remoteId: existing?.remoteId,
      ),
    );
    await data.notifications.resolve('requisitions', requisitionId);
    final refreshed = await refresh(requisitionId);
    await scanNotifications(userId, const {});
    return refreshed ?? requisition;
  }

  /// Works out a chain requisition's status and approved quantities from the
  /// approvals this device holds, and stores them locally only. The server
  /// does the same with everyone's approvals and its answer arrives on sync.
  Future<Requisition?> refresh(String requisitionId) async {
    final requisition = await data.requisitions.withLines(requisitionId);
    if (requisition == null || !requisition.usesApprovalChain) {
      return requisition;
    }
    final approvals = await data.requisitions.approvals.forRequisition(
      requisitionId,
    );
    final status = RequisitionWorkflow.deriveStatus(requisition, approvals);
    if (status != requisition.status) {
      final rejection = approvals.where(
        (a) =>
            a.decision == ApprovalDecision.rejected &&
            requisition.approverIds.contains(a.approverId),
      );
      await data.requisitions.writeLocalOnly(requisitionId, {
        'status': status.storageKey,
        if (status == RequisitionStatus.approved)
          'ready_at': DateTime.now().toUtc().toIso8601String(),
        if (status == RequisitionStatus.rejected && rejection.isNotEmpty)
          'rejection_reason': rejection.first.comment,
      });
    }
    if (status == RequisitionStatus.approved) {
      final quantities = RequisitionWorkflow.approvedQuantities(
        requisition,
        approvals,
      );
      for (final line in requisition.lines) {
        final approved = quantities[line.id] ?? line.quantityRequested;
        if (approved != line.quantityApproved) {
          await data.requisitions.lines.writeLocalOnly(line.id, {
            'quantity_approved': approved,
          });
        }
      }
    }
    return data.requisitions.withLines(requisitionId);
  }

  // ------------------------------------------------------------------ issue

  /// What can be issued per line right now, capped by stock on hand.
  Future<Map<String, int>> issuable(
    Requisition requisition, {
    bool bypass = false,
  }) async {
    final store = await data.ensureDefaultStore();
    final onHand = <String, int>{
      for (final line in requisition.lines)
        line.itemId: await data.movements.quantityOnHand(line.itemId, store.id),
    };
    return RequisitionWorkflow.issuable(
      requisition,
      onHand,
      ignoreApproval: bypass,
    );
  }

  /// Issues stock against a request.
  ///
  /// Normally only once it is approved; with [bypass] (an admin-granted
  /// permission) before the approvals are complete. Approval never reserves
  /// stock, so the store's quantity on hand is checked here, at the moment
  /// the goods actually leave.
  Future<Requisition> issue({
    required String requisitionId,
    required Map<String, int> quantities,
    required String userId,
    bool bypass = false,
  }) async {
    final requisition = await data.requisitions.withLines(requisitionId);
    if (requisition == null) {
      throw const RequisitionException('This request no longer exists.');
    }
    final early = requisition.status == RequisitionStatus.submitted;
    if (requisition.status != RequisitionStatus.approved &&
        !(early && bypass)) {
      throw RequisitionException(
        early
            ? 'This request is still waiting for approval.'
            : 'A ${requisition.status.label.toLowerCase()} request cannot be '
                  'issued.',
      );
    }

    final allowed = await issuable(requisition, bypass: early);
    final store = await data.ensureDefaultStore();
    final now = DateTime.now().toUtc();
    final issuedLines = <RequisitionLine>[];
    var anything = false;
    for (final line in requisition.lines) {
      final wanted = quantities[line.id] ?? 0;
      if (wanted < 0) {
        throw const RequisitionException('Quantities cannot be negative.');
      }
      final cap = allowed[line.id] ?? 0;
      if (wanted > cap) {
        final item = await data.items.findById(line.itemId);
        throw RequisitionException(
          'Only $cap of ${item?.name ?? 'an item'} can be issued now.',
        );
      }
      if (wanted > 0) {
        anything = true;
        final item = await data.items.findById(line.itemId);
        await data.movements.save(
          StockMovement(
            id: data.newId(),
            type: MovementType.issue,
            itemId: line.itemId,
            storeId: store.id,
            quantity: wanted,
            unitCost: item?.unitCost ?? 0,
            occurredAt: now,
            createdBy: userId,
            reference: requisition.code,
            requisitionId: requisition.id,
            note: early ? 'Issued before approval' : '',
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      issuedLines.add(
        line.copyWith(
          quantityIssued: line.quantityIssued + wanted,
          updatedAt: wanted > 0 ? now : line.updatedAt,
        ),
      );
    }
    if (!anything) {
      throw const RequisitionException('Enter a quantity to issue.');
    }

    final complete = issuedLines.every(
      (line) =>
          line.quantityIssued >=
          (early ? line.quantityRequested : line.quantityApproved),
    );
    final updated = requisition.copyWith(
      lines: issuedLines,
      status: complete ? RequisitionStatus.fulfilled : requisition.status,
      fulfilledAt: complete ? now : null,
      fulfilledBy: complete ? userId : null,
      issuedWithoutApproval: early ? true : null,
      updatedAt: now,
    );
    await data.requisitions.saveWithLines(updated);
    if (complete) {
      await data.notifications.resolve('requisitions', requisitionId);
    }
    return updated;
  }

  /// The requester withdraws a request that is not finished.
  Future<Requisition> cancel(String requisitionId) =>
      data.requisitions.cancel(requisitionId);

  // ---------------------------------------------------------- notifications

  /// Adds the notifications this device owes the signed-in user:
  ///  * approvers: a request is waiting for their signature;
  ///  * storekeepers: a request is approved and ready to issue;
  ///  * requesters: their request was approved, rejected or issued.
  ///
  /// Ids come from the event, so running this after every sync is safe.
  Future<void> scanNotifications(String userId, Set<String> permissions) async {
    if (userId.isEmpty) return;
    // Only recent activity: the first run after an upgrade must not flood the
    // bell with years of history.
    final since = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    final rows = await data.requisitions.raw(
      '''
      SELECT r.id, r.code, r.status, r.requested_by, r.approver_ids,
        IFNULL(u.full_name, '') AS requester_name,
        (SELECT COUNT(*) FROM requisition_approvals a
           WHERE a.requisition_id = r.id AND a.approver_id = ?
             AND a.deleted_at IS NULL) AS decided
      FROM requisitions r
      LEFT JOIN users u ON u.id = r.requested_by
      WHERE r.deleted_at IS NULL
        AND r.status IN ('submitted', 'approved', 'rejected', 'fulfilled',
                         'cancelled')
        AND r.updated_at >= ?
      ORDER BY r.requested_at DESC
      LIMIT 500
      ''',
      [userId, since],
    );

    for (final row in rows) {
      final id = row['id'].toString();
      final code = row['code'].toString();
      final status = RequisitionStatus.fromStorage(row['status'].toString());
      final requester = row['requester_name'].toString();
      final approvers = row['approver_ids']?.toString() ?? '[]';
      final mine = row['requested_by'] == userId;

      // Once a request moves on, stop asking about the step it left.
      if (status != RequisitionStatus.submitted) {
        await data.notifications.resolve(
          'requisitions',
          id,
          kind: 'approval_needed',
        );
      }
      if (status != RequisitionStatus.approved) {
        await data.notifications.resolve(
          'requisitions',
          id,
          kind: 'ready_to_issue',
        );
      }
      if (status == RequisitionStatus.cancelled) continue;

      if (status == RequisitionStatus.submitted &&
          approvers.contains('"$userId"') &&
          (row['decided'] as num? ?? 0) == 0) {
        await data.notifications.addOnce(
          id: 'approve:$id:$userId',
          kind: 'approval_needed',
          title: '$code needs your approval',
          body: requester.isEmpty ? '' : 'Requested by $requester',
          userId: userId,
          entity: 'requisitions',
          entityId: id,
        );
      }
      if (status == RequisitionStatus.approved) {
        await data.notifications.addOnce(
          id: 'ready:$id',
          kind: 'ready_to_issue',
          title: '$code is approved and ready to issue',
          body: requester.isEmpty ? '' : 'For $requester',
          permission: 'requisitions.fulfil',
          entity: 'requisitions',
          entityId: id,
        );
      }
      if (mine && status != RequisitionStatus.submitted) {
        await data.notifications.addOnce(
          id: 'mine:$id:${status.storageKey}',
          kind: 'request_update',
          title: switch (status) {
            RequisitionStatus.approved => 'Your request $code was approved',
            RequisitionStatus.rejected => 'Your request $code was rejected',
            RequisitionStatus.fulfilled => 'Your request $code was issued',
            _ => 'Your request $code was updated',
          },
          userId: userId,
          entity: 'requisitions',
          entityId: id,
        );
      }
    }
  }
}
