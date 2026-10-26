//
// Requisition approval rules, server side.
//
// This is the twin of lib/domain/requisition_workflow.dart. The server is the
// authority for a requisition's status: every device works the status out for
// display, but only the value computed here is synced back to everyone.
// Change both files together.
//

const CLIENT_SET = { draft: true, cancelled: true, fulfilled: true };

function parseList(value) {
  if (Array.isArray(value)) return value.map(String);
  if (!value) return [];
  try {
    const parsed = JSON.parse(String(value));
    return Array.isArray(parsed) ? parsed.map(String) : [];
  } catch (_) {
    return [];
  }
}

function parseQuantities(value) {
  if (value && typeof value === "object" && !Array.isArray(value)) return value;
  if (!value) return {};
  try {
    const parsed = JSON.parse(String(value));
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch (_) {
    return {};
  }
}

function requiredSignatures(approverCount, wanted) {
  if (approverCount <= 0) return 0;
  const n = Number(wanted) || 0;
  if (n <= 0) return approverCount;
  return Math.min(Math.max(1, n), approverCount);
}

// approvals: [{ approver, decision, superseded }], approver = local user id.
function deriveStatus(current, approverIds, approvalsRequired, approvals) {
  if (CLIENT_SET[current]) return current;
  if (!approverIds.length) return current;

  const valid = approvals.filter((a) => !a.superseded);
  if (valid.some((a) => a.decision === "override")) return "approved";
  const assigned = valid.filter((a) => approverIds.indexOf(a.approver) >= 0);
  if (assigned.some((a) => a.decision === "rejected")) return "rejected";
  const signed = {};
  for (const a of assigned) {
    if (a.decision === "approved") signed[a.approver] = true;
  }
  const count = Object.keys(signed).length;
  return count >= requiredSignatures(approverIds.length, approvalsRequired)
    ? "approved"
    : "submitted";
}

// Which status changes a device may push. Everything else is either derived
// here or a stale device trying to reopen something that is already closed.
function allowedClientTransition(from, to) {
  if (from === to) return true;
  if (!from) return true; // first time the server sees this requisition
  const allowed = {
    draft: ["submitted", "cancelled"],
    submitted: ["cancelled", "fulfilled"],
    approved: ["fulfilled"],
  };
  return (allowed[from] || []).indexOf(to) >= 0;
}

module.exports = {
  parseList,
  parseQuantities,
  requiredSignatures,
  deriveStatus,
  allowedClientTransition,
};
