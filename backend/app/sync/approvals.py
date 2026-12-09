"""Requisition approval rules — the Python twin of pb_hooks/approvals.js.

The server is the authority for a requisition's status: every device works the
status out for display, but only the value computed here is synced back to
everyone. Keep this in step with approvals.js and the Flutter
lib/domain/requisition_workflow.dart.
"""

from __future__ import annotations

import json
from typing import Any

# Statuses a device sets directly; the chain never overrides these.
_CLIENT_SET = {"draft", "cancelled", "fulfilled"}


def parse_list(value: Any) -> list[str]:
    """A JSON/text/list value as a list of strings (tolerant of all shapes)."""
    decoded = _decode(value)
    if isinstance(decoded, list):
        return [str(v) for v in decoded]
    return []


def parse_quantities(value: Any) -> dict[str, Any]:
    """A JSON object of per-line approved quantities."""
    decoded = _decode(value)
    if isinstance(decoded, dict):
        return decoded
    return {}


def _decode(value: Any) -> Any:
    if value is None or value == "":
        return None
    if isinstance(value, (list, dict)):
        return value
    if isinstance(value, (bytes, bytearray)):
        value = value.decode("utf-8", "ignore")
    if isinstance(value, str):
        try:
            return json.loads(value)
        except (ValueError, TypeError):
            return None
    return value


def required_signatures(approver_count: int, wanted: Any) -> int:
    if approver_count <= 0:
        return 0
    try:
        n = int(wanted or 0)
    except (TypeError, ValueError):
        n = 0
    if n <= 0:
        return approver_count
    return min(max(1, n), approver_count)


def derive_status(
    current: str,
    approver_ids: list[str],
    approvals_required: Any,
    approvals: list[dict[str, Any]],
) -> str:
    """Work out a requisition's status from its approval rows.

    ``approvals`` items: ``{"approver": local_id, "decision": str,
    "superseded": bool}``.
    """
    if current in _CLIENT_SET:
        return current
    if not approver_ids:
        return current

    valid = [a for a in approvals if not a.get("superseded")]
    if any(a.get("decision") == "override" for a in valid):
        return "approved"
    assigned = [a for a in valid if a.get("approver") in approver_ids]
    if any(a.get("decision") == "rejected" for a in assigned):
        return "rejected"
    signed = {a["approver"] for a in assigned if a.get("decision") == "approved"}
    if len(signed) >= required_signatures(len(approver_ids), approvals_required):
        return "approved"
    return "submitted"


def allowed_client_transition(from_status: str, to_status: str) -> bool:
    """Which status changes a device may push; everything else is derived."""
    if from_status == to_status:
        return True
    if not from_status:
        return True
    allowed = {
        "draft": ["submitted", "cancelled"],
        "submitted": ["cancelled", "fulfilled"],
        "approved": ["fulfilled"],
    }
    return to_status in allowed.get(from_status, [])
