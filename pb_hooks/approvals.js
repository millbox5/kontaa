//
// Requisition approval rules, server side.
//
// This is the twin of lib/domain/requisition_workflow.dart. The server is the
// authority for a requisition's status: every device works the status out for
// display, but only the value computed here is synced back to everyone.
// Change both files together.
//

const CLIENT_SET = { draft: true, cancelled: true, fulfilled: true };

// PocketBase hands JSON fields to JavaScript as raw bytes: `record.get()`
// returns an array of character codes, not the list it holds. Older code that
// copied such a value back has also *stored* lists of character codes. This
// reads every one of those shapes back into the real value.
function decodeJson(value) {
  if (value === null || value === undefined || value === "") return null;
  if (typeof value === "string") {
    try {
      const parsed = decodeJson(JSON.parse(value));
      return parsed === undefined ? null : parsed;
    } catch (_) {
      return null;
    }
  }
  if (Array.isArray(value) || (typeof value === "object" && typeof value.length === "number")) {
    const list = Array.from(value);
    const bytes =
      list.length > 1 &&
      list.every((n) => typeof n === "number" && n >= 0 && n < 256 && Math.floor(n) === n) &&
      (list[0] === 91 || list[0] === 123 || list[0] === 34); // [ { "
    if (bytes) {
      try {
        return JSON.parse(String.fromCharCode.apply(null, list));
      } catch (_) {
        return list;
      }
    }
    return list;
  }
  return value;
}

// The value of a JSON field on a record.
function jsonField(record, name) {
  if (!record) return null;
  let raw = "";
  try {
    raw = record.getString(name);
  } catch (_) {
    raw = "";
  }
  const parsed = decodeJson(raw);
  if (parsed !== null) return parsed;
  try {
    return decodeJson(record.get(name));
  } catch (_) {
    return null;
  }
}

function parseList(value) {
  const decoded = decodeJson(value);
  return Array.isArray(decoded) ? decoded.map(String) : [];
}

function parseQuantities(value) {
  const decoded = decodeJson(value);
  return decoded && typeof decoded === "object" && !Array.isArray(decoded) ? decoded : {};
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
  decodeJson,
  jsonField,
  parseList,
  parseQuantities,
  requiredSignatures,
  deriveStatus,
  allowedClientTransition,
};
