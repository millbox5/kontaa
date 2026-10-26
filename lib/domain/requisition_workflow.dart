import 'enums.dart';
import 'models/requisition.dart';

/// The approval rules, kept pure so the device and the server agree.
///
/// `pb_hooks/approvals.js` carries the same rules for the server. Change both
/// together: the test in `test/domain/requisition_workflow_test.dart` pins the
/// behaviour.
class RequisitionWorkflow {
  RequisitionWorkflow._();

  /// The status a requisition should have, given every approval it has.
  ///
  /// Draft, cancelled and issued are set by people and never change here.
  /// Everything else follows from the signatures:
  ///  * an admin override approves at once;
  ///  * one rejection from an assigned approver rejects;
  ///  * enough approvals from assigned approvers make it ready to issue.
  static RequisitionStatus deriveStatus(
    Requisition requisition,
    Iterable<RequisitionApproval> approvals,
  ) {
    final current = requisition.status;
    if (current == RequisitionStatus.draft ||
        current == RequisitionStatus.cancelled ||
        current == RequisitionStatus.fulfilled) {
      return current;
    }
    // A request without an approval chain keeps the old single-step flow.
    if (!requisition.usesApprovalChain) return current;

    final valid = approvals.where((a) => !a.superseded && a.deletedAt == null);
    if (valid.any((a) => a.decision == ApprovalDecision.override)) {
      return RequisitionStatus.approved;
    }
    final assigned = valid.where(
      (a) => requisition.approverIds.contains(a.approverId),
    );
    if (assigned.any((a) => a.decision == ApprovalDecision.rejected)) {
      return RequisitionStatus.rejected;
    }
    final signed = assigned
        .where((a) => a.decision == ApprovalDecision.approved)
        .map((a) => a.approverId)
        .toSet()
        .length;
    return signed >= requiredSignatures(requisition)
        ? RequisitionStatus.approved
        : RequisitionStatus.submitted;
  }

  /// Signatures needed, never more than the number of approvers.
  static int requiredSignatures(Requisition requisition) {
    final count = requisition.approverIds.length;
    if (count == 0) return 0;
    final wanted = requisition.approvalsRequired;
    return wanted <= 0 ? count : wanted.clamp(1, count);
  }

  /// The approved quantity per line: the smallest amount any approver agreed
  /// to, never more than was requested. An override sets it outright.
  static Map<String, int> approvedQuantities(
    Requisition requisition,
    Iterable<RequisitionApproval> approvals,
  ) {
    final valid = approvals
        .where((a) => !a.superseded && a.deletedAt == null)
        .toList();
    final override = valid
        .where((a) => a.decision == ApprovalDecision.override)
        .toList();
    final signers = override.isNotEmpty
        ? override
        : valid.where(
            (a) =>
                a.decision == ApprovalDecision.approved &&
                requisition.approverIds.contains(a.approverId),
          );

    return {
      for (final line in requisition.lines)
        line.id: signers
            .fold<int>(line.quantityRequested, (lowest, a) {
              final agreed = a.lineQuantities[line.id];
              if (agreed == null) return lowest;
              return agreed < lowest ? agreed : lowest;
            })
            .clamp(0, line.quantityRequested),
    };
  }

  /// Whether [userId] still has to sign [requisition].
  static bool isWaitingOn(
    Requisition requisition,
    Iterable<RequisitionApproval> approvals,
    String userId,
  ) {
    if (requisition.status != RequisitionStatus.submitted) return false;
    if (!requisition.approverIds.contains(userId)) return false;
    return !approvals.any(
      (a) => a.approverId == userId && !a.superseded && a.deletedAt == null,
    );
  }

  /// Whether a user may sign this requisition at all.
  static bool canDecide(
    Requisition requisition, {
    required String userId,
    required bool canOverride,
    required bool canApproveLegacy,
  }) {
    if (requisition.status != RequisitionStatus.submitted) return false;
    if (canOverride) return true;
    if (requisition.usesApprovalChain) {
      return requisition.approverIds.contains(userId);
    }
    return canApproveLegacy;
  }

  /// Stock that can be issued now for each line: what is still owed, capped
  /// by what the store holds. Approval never reserves stock, so this is the
  /// moment the shortage, if any, shows up.
  static Map<String, int> issuable(
    Requisition requisition,
    Map<String, int> onHandByItem, {
    bool ignoreApproval = false,
  }) {
    final remaining = Map<String, int>.from(onHandByItem);
    final result = <String, int>{};
    for (final line in requisition.lines) {
      final owed = ignoreApproval
          ? line.quantityRequested - line.quantityIssued
          : line.quantityApproved - line.quantityIssued;
      final available = remaining[line.itemId] ?? 0;
      final take = owed <= 0 ? 0 : (owed < available ? owed : available);
      result[line.id] = take < 0 ? 0 : take;
      remaining[line.itemId] = available - result[line.id]!;
    }
    return result;
  }
}
