"""The sync engine — the Python twin of pb_hooks/sync.js.

The app is offline-first and keeps its own UUIDs. Every synced table here is
keyed by that UUID (the ``id`` column), so a relation simply stores the other
row's UUID and no id translation is needed — the big simplification over the
PocketBase adapter, where the app UUID lived in a separate ``client_id`` field.

Everything is server-authoritative: the same permission, staff-scoping,
unit-cost-hiding, dedup-by-code, soft-delete and approval-recompute rules the
PocketBase hooks enforced are enforced here, so hiding a screen on the client
never leaks a stock figure or a cost onto a machine that should not see it.

``auth`` is the signed-in account as a plain dict::

    {"id": <uuid>, "school": <code>, "role": <code>,
     "permissions": [<code>, ...], "status": "active"}

A ``None`` auth means a superuser/admin caller (no restrictions), matching the
hooks' ``isSuperuser`` path.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Any

from app.sync import approvals as ap

# Order matters: a parent must be writable before its children on a push, and
# pulled in an order where relations already exist on the device.
SYNC_ENTITIES: tuple[str, ...] = (
    "roles",
    "categories",
    "departments",
    "stores",
    "suppliers",
    "items",
    "users",
    "department_approvers",
    "requisitions",
    "requisition_lines",
    "requisition_approvals",
    "stock_takes",
    "stock_take_lines",
    "stock_movements",
)

# Clients that send schema>=5 understand departments and the approval chain.
SCHEMA_APPROVALS = 5

STAFF_ROLE = "normal_staff"
STAFF_PULL = {
    "roles": True,
    "categories": True,
    "departments": True,
    "stores": True,
    "items": True,
    "users": True,
    "requisitions": True,
    "requisition_lines": True,
    "requisition_approvals": True,
}
STAFF_PUSH = {"requisitions": True, "requisition_lines": True, "stores": True}

# Master data whose `code` is unique per school (globally for shared roles).
CODE_ENTITIES = {
    "categories": True,
    "departments": True,
    "stores": True,
    "suppliers": True,
    "items": True,
    "roles": True,
}

_PK = {"users": "record_id"}

# Beyond the staff rule: extra permissions a push needs. Requisitions, lines,
# approvals and stores are checked by their own pushers; users by push_user.
WRITE_PERMISSIONS = {
    "categories": ["inventory.create", "inventory.edit"],
    "items": ["inventory.create", "inventory.edit"],
    "suppliers": ["suppliers.create", "suppliers.edit"],
    "stock_movements": ["stock.create", "stock.edit", "stock.approve", "requisitions.fulfil"],
    "stock_takes": ["stock.create", "stock.edit", "stock.approve"],
    "stock_take_lines": ["stock.create", "stock.edit", "stock.approve"],
    "roles": ["users.roles"],
}
DELETE_PERMISSIONS = {
    "categories": ["inventory.delete"],
    "items": ["inventory.delete"],
    "suppliers": ["suppliers.delete"],
    "stock_movements": ["stock.edit", "stock.approve"],
    "stock_takes": ["stock.edit", "stock.approve"],
    "stock_take_lines": ["stock.create", "stock.edit", "stock.approve"],
    "roles": ["users.roles"],
    "users": ["users.manage"],
}

# A row is live unless deleted_at is set to a non-empty value.
_LIVE = "(deleted_at IS NULL OR deleted_at = '')"


# --------------------------------------------------------------------------- #
# Errors — mapped to HTTP status codes by the API layer.
# --------------------------------------------------------------------------- #


class SyncError(Exception):
    status = 400


class BadRequest(SyncError):
    status = 400


class Forbidden(SyncError):
    status = 403


class Unauthorized(SyncError):
    status = 401


# --------------------------------------------------------------------------- #
# Scalars
# --------------------------------------------------------------------------- #


def text(value: Any, max_len: int = 0) -> str:
    s = ("" if value is None else str(value)).strip()
    return s[:max_len] if max_len else s


def as_int(value: Any) -> int:
    try:
        n = float(value)
    except (TypeError, ValueError):
        return 0
    if n != n or n in (float("inf"), float("-inf")):
        return 0
    return int(n)


def as_float(value: Any) -> float:
    try:
        n = float(value)
    except (TypeError, ValueError):
        return 0.0
    if n != n or n in (float("inf"), float("-inf")):
        return 0.0
    return n


def as_bool(value: Any) -> bool:
    if value is True or value == 1:
        return True
    if value is False or value == 0 or value is None:
        return False
    return str(value).lower() in ("1", "true", "yes")


def date_text(value: Any) -> str:
    """App timestamp as stored text. Kept ISO (with 'T') as the app sends it."""
    return text(value, 64)


def now_text() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def now_cursor() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _dumps(value: Any) -> str:
    return json.dumps(value, separators=(",", ":"))


# --------------------------------------------------------------------------- #
# Auth helpers
# --------------------------------------------------------------------------- #


def is_staff(auth: dict | None) -> bool:
    return bool(auth) and auth.get("role") == STAFF_ROLE


def has_permission(auth: dict | None, code: str) -> bool:
    if auth is None:
        return True  # superuser/admin
    perms = auth.get("permissions") or []
    return code in perms


def require_requisition_issue_permission(requisition: dict | None, auth: dict | None) -> None:
    if has_permission(auth, "requisitions.bypass"):
        return
    if not requisition or requisition.get("status") not in ("approved", "fulfilled"):
        raise Forbidden("Requisition items can only be issued after approval.")


def require_issue_quantity_within_limit(quantity: int, limit: int) -> None:
    if quantity > limit:
        raise BadRequest("The issued quantity exceeds the requisition limit.")


def local_user_id(auth: dict) -> str:
    return text(auth.get("id"), 64)


def school_of(auth: dict | None) -> str:
    return text(auth.get("school"), 64) if auth else ""


# --------------------------------------------------------------------------- #
# Row access
# --------------------------------------------------------------------------- #


def _pk(entity: str) -> str:
    return _PK.get(entity, "id")


def _get(conn: Any, entity: str, row_id: str) -> dict | None:
    rid = text(row_id, 64)
    if not rid:
        return None
    with conn.cursor() as cur:
        cur.execute(f"SELECT * FROM `{entity}` WHERE `{_pk(entity)}` = %s", (rid,))
        return cur.fetchone()


def _get_by_code(conn: Any, entity: str, code: str, school: str) -> dict | None:
    value = text(code, 64)
    if not value or not CODE_ENTITIES.get(entity):
        return None
    with conn.cursor() as cur:
        if entity == "roles":
            cur.execute(
                "SELECT * FROM roles WHERE code = %s AND school_code = '' LIMIT 1",
                (value,),
            )
        else:
            cur.execute(
                f"SELECT * FROM `{entity}` WHERE code = %s AND school_code = %s LIMIT 1",
                (value, school or ""),
            )
        return cur.fetchone()


def _save(conn: Any, entity: str, values: dict[str, Any]) -> None:
    """INSERT ... ON DUPLICATE KEY UPDATE for the columns in ``values``.

    Only the named columns are touched, so server-owned columns a push does not
    carry (a user's password, a deactivation stamp) are never clobbered.
    """
    cols = list(values.keys())
    pk = _pk(entity)
    placeholders = ", ".join(["%s"] * len(cols))
    updates = ", ".join(f"`{c}` = VALUES(`{c}`)" for c in cols if c != pk)
    sql = (
        f"INSERT INTO `{entity}` (" + ", ".join(f"`{c}`" for c in cols) + ") "
        f"VALUES ({placeholders})"
    )
    if updates:
        sql += f" ON DUPLICATE KEY UPDATE {updates}"
    with conn.cursor() as cur:
        cur.execute(sql, [values[c] for c in cols])


def _update(conn: Any, entity: str, row_id: str, values: dict[str, Any]) -> None:
    if not values:
        return
    sets = ", ".join(f"`{c}` = %s" for c in values)
    params = list(values.values()) + [row_id]
    with conn.cursor() as cur:
        cur.execute(
            f"UPDATE `{entity}` SET {sets} WHERE `{_pk(entity)}` = %s", params
        )


# --------------------------------------------------------------------------- #
# Identity resolution (aliases carry the dedup-by-code case)
# --------------------------------------------------------------------------- #


def canonical_id(conn: Any, entity: str, local_id: str) -> str:
    rid = text(local_id, 64)
    if not rid:
        return ""
    with conn.cursor() as cur:
        cur.execute(
            "SELECT canonical_id FROM sync_aliases WHERE entity = %s AND alias_id = %s",
            (entity, rid),
        )
        row = cur.fetchone()
    return row["canonical_id"] if row else rid


def _record_alias(conn: Any, entity: str, alias_id: str, canonical: str, school: str) -> None:
    alias_id = text(alias_id, 64)
    canonical = text(canonical, 64)
    if not alias_id or not canonical or alias_id == canonical:
        return
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO sync_aliases (entity, alias_id, canonical_id, school_code, created_at) "
            "VALUES (%s, %s, %s, %s, %s) "
            "ON DUPLICATE KEY UPDATE canonical_id = VALUES(canonical_id)",
            (entity, alias_id, canonical, school or "", now_cursor()),
        )


def _exists(conn: Any, entity: str, row_id: str) -> bool:
    if not text(row_id, 64):
        return False
    with conn.cursor() as cur:
        cur.execute(f"SELECT 1 FROM `{entity}` WHERE `{_pk(entity)}` = %s", (row_id,))
        return cur.fetchone() is not None


def resolve_relation(conn: Any, entity: str, local_id: str, school: str) -> str:
    rid = text(local_id, 64)
    if not rid:
        return ""
    canonical = canonical_id(conn, entity, rid)
    return canonical if _exists(conn, entity, canonical) else ""


def resolve_user(conn: Any, local_id: str, school: str, fallback: str) -> str:
    rid = text(local_id, 64)
    if rid:
        canonical = canonical_id(conn, "users", rid)
        if _exists(conn, "users", canonical):
            return canonical
        with conn.cursor() as cur:
            cur.execute(
                "SELECT record_id FROM users WHERE username = %s LIMIT 1",
                (rid.lower(),),
            )
            row = cur.fetchone()
            if row:
                return row["record_id"]
    return fallback or ""


def canonical_user_local_id(conn: Any, local_id: str, school: str) -> str:
    resolved = resolve_user(conn, local_id, school, "")
    return resolved or text(local_id, 64)


def role_code_for(conn: Any, role_local_id: str, school: str) -> str:
    rid = text(role_local_id, 64)
    if not rid:
        return "viewer"
    role = _get(conn, "roles", canonical_id(conn, "roles", rid))
    if role:
        return role.get("code") or "viewer"
    if rid.startswith("role_"):
        return rid[5:]
    return "viewer"


def role_record_for(conn: Any, code: str, school: str) -> dict | None:
    value = text(code, 64)
    if not value:
        return None
    with conn.cursor() as cur:
        cur.execute(
            "SELECT * FROM roles WHERE code = %s AND school_code = %s LIMIT 1",
            (value, school or ""),
        )
        row = cur.fetchone()
        if row:
            return row
        cur.execute("SELECT * FROM roles WHERE code = %s LIMIT 1", (value,))
        return cur.fetchone()


def role_permissions(conn: Any, code: str, school: str) -> list[str]:
    role = role_record_for(conn, code, school)
    if not role:
        return []
    return [str(p) for p in ap.parse_list(role.get("permissions"))]


# --------------------------------------------------------------------------- #
# Common payload shaping
# --------------------------------------------------------------------------- #


def _common(payload: dict, school: str) -> dict[str, Any]:
    """The columns every synced table shares."""
    return {
        "school_code": school or "",
        "created_at": date_text(payload.get("created_at")),
        "updated_at": date_text(payload.get("updated_at")),
        "deleted_at": date_text(payload.get("deleted_at")) or None,
        "updated": now_cursor(),
    }


# --------------------------------------------------------------------------- #
# Entity writers
# --------------------------------------------------------------------------- #


def push_category(conn, auth, payload, existing):
    school = school_of(auth)
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 191),
        description=text(payload.get("description"), 500),
        icon_name=text(payload.get("icon_name"), 64),
        is_active=1 if as_bool(payload.get("is_active")) else 0,
    )
    _save_with_alias(conn, "categories", row, payload, existing, school)
    return row["id_effective"]


def push_store(conn, auth, payload, existing):
    school = school_of(auth)
    if is_staff(auth):
        # A staff machine that has not pulled yet makes its own default store.
        # Accept it without creating anything once the school has a store.
        current = existing or _first(conn, "stores", "school_code = %s", (school,))
        if current:
            return current[_pk("stores")]
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 191),
        location=text(payload.get("location"), 191),
        custodian=text(payload.get("custodian"), 191),
        is_default=1 if as_bool(payload.get("is_default")) else 0,
    )
    _save_with_alias(conn, "stores", row, payload, existing, school)
    return row["id_effective"]


def push_supplier(conn, auth, payload, existing):
    school = school_of(auth)
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 191),
        tin=text(payload.get("tin"), 64),
        contact_person=text(payload.get("contact_person"), 191),
        phone=text(payload.get("phone"), 32),
        email=text(payload.get("email"), 191),
        address=text(payload.get("address"), 255),
        category=text(payload.get("category"), 96),
        is_active=1 if as_bool(payload.get("is_active")) else 0,
        notes=text(payload.get("notes"), 500),
    )
    _save_with_alias(conn, "suppliers", row, payload, existing, school)
    return row["id_effective"]


def push_item(conn, auth, payload, existing):
    school = school_of(auth)
    category_id = resolve_relation(conn, "categories", payload.get("category_id"), school)
    if not category_id:
        raise BadRequest("The item's category has not reached the server yet.")
    supplier_id = resolve_relation(conn, "suppliers", payload.get("supplier_id"), school)
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        category_id=category_id,
        supplier_id=supplier_id,
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 191),
        description=text(payload.get("description"), 500),
        barcode=text(payload.get("barcode"), 64),
        unit=text(payload.get("unit"), 32) or "piece",
        reorder_level=max(0, as_int(payload.get("reorder_level"))),
        reorder_quantity=max(0, as_int(payload.get("reorder_quantity"))),
        unit_cost=max(0.0, as_float(payload.get("unit_cost"))),
        is_active=1 if as_bool(payload.get("is_active")) else 0,
    )
    if "department_id" in payload:
        row["department_id"] = resolve_relation(
            conn, "departments", payload.get("department_id"), school
        )
    _save_with_alias(conn, "items", row, payload, existing, school)
    return row["id_effective"]


def push_role(conn, auth, payload, existing):
    school = school_of(auth)
    if auth is not None and not has_permission(auth, "users.roles"):
        raise Forbidden("Only an administrator can change roles.")
    # Built-in shared roles may be created once but never rewritten for everyone.
    if auth is not None and existing and not existing.get("school_code") and as_bool(existing.get("is_system")):
        return existing["id"]
    if (
        auth is not None
        and existing
        and existing.get("school_code")
        and existing.get("school_code") != school
    ):
        raise Forbidden("That role belongs to another school.")
    is_system = as_bool(payload.get("is_system"))
    permissions = payload.get("permissions")
    permissions = permissions if isinstance(permissions, list) else []
    row = _common(payload, "" if is_system else school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 96),
        description=text(payload.get("description"), 255),
        is_system=1 if is_system else 0,
        permissions=_dumps([str(p) for p in permissions]),
    )
    _save_with_alias(conn, "roles", row, payload, existing, school)
    return row["id_effective"]


def push_own_profile(conn, auth, payload):
    """The fields a person may change on their own account without users.manage."""
    values: dict[str, Any] = {"updated": now_cursor()}
    if payload.get("full_name") is not None and text(payload.get("full_name"), 191):
        values["full_name"] = text(payload.get("full_name"), 191)
    if payload.get("phone") is not None:
        values["phone"] = text(payload.get("phone"), 32)
    if payload.get("job_title") is not None:
        values["job_title"] = text(payload.get("job_title"), 96)
    _update(conn, "users", auth["id"], values)
    return auth["id"]


def push_user(conn, auth, payload, existing):
    school = school_of(auth)
    email = text(payload.get("email"), 191).lower()
    username = text(payload.get("username"), 96).lower()
    role_code = role_code_for(conn, payload.get("role_id"), school)
    active = as_bool(payload.get("is_active"))
    status = "active" if active else "suspended"

    if not has_permission(auth, "users.manage"):
        own_id = text(payload.get("id"), 64)
        own = (existing and existing.get("record_id") == auth["id"]) or own_id == auth["id"]
        if not own:
            raise Forbidden("Only an administrator can change staff accounts.")
        return push_own_profile(conn, auth, payload)
    if role_code == "super_admin" and auth.get("role") != "super_admin":
        raise Forbidden("Only a system administrator can grant that role.")

    record = existing
    if not record and email:
        record = _first(conn, "users", "LOWER(email) = %s", (email,))
    if not record and username:
        record = _first(conn, "users", "LOWER(username) = %s", (username,))
    if record and record.get("school_code") and record.get("school_code") != school:
        raise BadRequest(
            "This email already has an account at another school. Use a different email."
        )
    created = record is None
    record_id = record["record_id"] if record else text(payload.get("id"), 64)
    if not record_id:
        raise BadRequest("The record has no id.")

    if created and not email:
        raise BadRequest(
            "Add an email address to this staff account before it can sign in online."
        )
    # The id a staff account is pushed under aliases to the surviving row when
    # an email/username match adopted a different one.
    if record and record["record_id"] != text(payload.get("id"), 64):
        _record_alias(conn, "users", payload.get("id"), record["record_id"], school)

    values: dict[str, Any] = {
        "record_id": record_id,
        "install_id": record.get("install_id") if record else "",
        "school_code": school,
        "email": email or (record.get("email") if record else ""),
        "username": username or (record.get("username") if record else "") or email,
        "full_name": text(payload.get("full_name"), 191),
        "role": role_code,
        "phone": text(payload.get("phone"), 32),
        "department": text(payload.get("department"), 96),
        "status": status,
        "is_active": 1 if active else 0,
        "client_id": record_id,
        "created_at": date_text(payload.get("created_at")),
        "updated_at": date_text(payload.get("updated_at")),
        "deleted_at": date_text(payload.get("deleted_at")) or None,
        "permissions": _dumps(role_permissions(conn, role_code, school)),
        "updated": now_cursor(),
        "synced_at": now_cursor(),
    }
    last_login = date_text(payload.get("last_login_at"))
    if last_login:
        values["last_login_at"] = last_login
    if payload.get("job_title") is not None:
        values["job_title"] = text(payload.get("job_title"), 96)
    # A fresh remote account has no password and must set one on first login.
    # The app never uploads password material, and a push must never send a
    # person who already chose a password back to "must change".
    if created:
        values["must_change_password"] = 1
        values["verified"] = 1
    # The signature is never taken from a push (only /api/v1/me/signature).

    _save(conn, "users", values)
    return record_id


def push_department(conn, auth, payload, existing):
    if not has_permission(auth, "departments.manage"):
        raise Forbidden("Only an administrator can change departments.")
    school = school_of(auth)
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        name=text(payload.get("name"), 191),
        description=text(payload.get("description"), 500),
        approvals_required=max(0, as_int(payload.get("approvals_required"))),
        max_approvers=max(1, as_int(payload.get("max_approvers")) or 5),
        is_active=1 if as_bool(payload.get("is_active")) else 0,
    )
    _save_with_alias(conn, "departments", row, payload, existing, school)
    return row["id_effective"]


def push_department_approver(conn, auth, payload, existing):
    if not has_permission(auth, "departments.manage"):
        raise Forbidden("Only an administrator can assign approvers.")
    school = school_of(auth)
    department_id = resolve_relation(conn, "departments", payload.get("department_id"), school)
    if not department_id:
        raise BadRequest("The department has not reached the server yet.")
    user_id = resolve_user(conn, payload.get("user_id"), school, "")
    if not user_id:
        raise BadRequest("The approver has not reached the server yet.")

    department = _get(conn, "departments", department_id)
    limit = max(1, as_int(department.get("max_approvers") if department else 0) or 5)
    if not existing:
        current = _count(
            conn,
            "department_approvers",
            f"department_id = %s AND {_LIVE}",
            (department_id,),
        )
        if current >= limit:
            raise BadRequest(f"This department already has {limit} approvers.")

    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        department_id=department_id,
        user_id=user_id,
        user_local=user_id,
        position=max(0, as_int(payload.get("position"))),
        assigned_by=auth["id"],
    )
    if payload.get("sign_label") is not None:
        row["sign_label"] = text(payload.get("sign_label"), 64)
    if payload.get("title") is not None:
        row["title"] = text(payload.get("title"), 96)
    _save_with_alias(conn, "department_approvers", row, payload, existing, school)
    return row["id_effective"]


def push_requisition(conn, auth, payload, existing):
    school = school_of(auth)
    previous = existing.get("status") if existing else ""
    wanted = text(payload.get("status"), 32) or "draft"

    if is_staff(auth):
        requester = resolve_user(conn, payload.get("requested_by"), school, auth["id"])
        if requester != auth["id"]:
            raise Forbidden("You can only send your own requests.")

    row = _common(payload, school)
    req_id = text(payload.get("id"), 64)
    row.update(
        id=req_id,
        code=text(payload.get("code"), 64),
        department=text(payload.get("department"), 96),
        requested_by=resolve_user(conn, payload.get("requested_by"), school, auth["id"]),
        requested_at=date_text(payload.get("requested_at")),
        purpose=text(payload.get("purpose"), 500),
        store_id=resolve_relation(conn, "stores", payload.get("store_id"), school),
        fulfilled_at=date_text(payload.get("fulfilled_at")),
        fulfilled_by=resolve_user(conn, payload.get("fulfilled_by"), school, ""),
    )

    # The approver list is a snapshot taken at submission. Only someone who
    # manages departments may change it afterwards.
    stored_approvers = ap.parse_list(existing.get("approver_ids")) if existing else []
    sent_approvers = ap.parse_list(payload.get("approver_ids"))
    chosen = (
        stored_approvers
        if stored_approvers and not has_permission(auth, "departments.manage")
        else sent_approvers
    )
    approvers: list[str] = []
    for a in chosen:
        canonical = canonical_user_local_id(conn, a, school)
        if canonical and canonical not in approvers:
            approvers.append(canonical)
    if "department_id" in payload:
        row["department_id"] = resolve_relation(
            conn, "departments", payload.get("department_id"), school
        )
    row["approver_ids"] = _dumps(approvers)
    if not stored_approvers or has_permission(auth, "departments.manage"):
        row["approvals_required"] = max(0, as_int(payload.get("approvals_required")))

    if approvers:
        # The chain decides approved/rejected. A device may only make the
        # changes a person makes by hand: submit, cancel, issue.
        nxt = previous or wanted
        if ap.allowed_client_transition(previous, wanted):
            if (
                wanted == "fulfilled"
                and previous == "submitted"
                and not has_permission(auth, "requisitions.bypass")
            ):
                nxt = previous
            elif wanted in ("approved", "rejected"):
                nxt = previous or "submitted"
            else:
                nxt = wanted
        row["status"] = nxt
        if wanted == "fulfilled" and previous == "submitted" and nxt == "fulfilled":
            row["issued_without_approval"] = 1
    else:
        # Old single-approver flow, unchanged for older clients.
        row["status"] = wanted
        row["approved_by"] = resolve_user(conn, payload.get("approved_by"), school, "")
        row["approved_at"] = date_text(payload.get("approved_at"))
        row["rejection_reason"] = text(payload.get("rejection_reason"), 500)
    if payload.get("issued_without_approval") is not None and as_bool(
        payload.get("issued_without_approval")
    ):
        row["issued_without_approval"] = 1

    _save_with_alias(conn, "requisitions", row, payload, existing, school)
    effective = row["id_effective"]
    if approvers:
        recompute_requisition(conn, effective)
    return effective


def recompute_requisition(conn: Any, requisition_id: str) -> None:
    """Derive a requisition's status and per-line approved quantities."""
    requisition = _get(conn, "requisitions", requisition_id)
    if not requisition:
        return
    approver_ids = ap.parse_list(requisition.get("approver_ids"))
    if not approver_ids:
        return

    with conn.cursor() as cur:
        cur.execute(
            f"SELECT * FROM requisition_approvals WHERE requisition_id = %s AND {_LIVE} "
            "ORDER BY received_at",
            (requisition_id,),
        )
        rows = list(cur.fetchall())
    approvals = [
        {
            "approver": r.get("approver_local"),
            "decision": r.get("decision"),
            "superseded": as_bool(r.get("superseded")),
            "quantities": ap.parse_quantities(r.get("line_quantities")),
        }
        for r in rows
    ]

    current = requisition.get("status") or ""
    nxt = ap.derive_status(current, approver_ids, requisition.get("approvals_required"), approvals)
    now = now_text()
    if nxt != current:
        changes: dict[str, Any] = {"status": nxt, "updated_at": now, "updated": now_cursor()}
        if nxt == "approved" and not requisition.get("ready_at"):
            changes["ready_at"] = now
        override = next((r for r in rows if r.get("decision") == "override"), None)
        if override:
            changes["override_by"] = override.get("approver")
            changes["override_reason"] = override.get("comment")
        if nxt == "rejected":
            rejection = next(
                (
                    r
                    for r in rows
                    if r.get("decision") == "rejected"
                    and r.get("approver_local") in approver_ids
                ),
                None,
            )
            if rejection:
                changes["rejection_reason"] = rejection.get("comment")
        _update(conn, "requisitions", requisition_id, changes)
        requisition["status"] = nxt

    # Approved quantity per line: the smallest amount any signer agreed to.
    overrides = [a for a in approvals if a["decision"] == "override" and not a["superseded"]]
    signers = overrides or [
        a
        for a in approvals
        if a["decision"] == "approved"
        and not a["superseded"]
        and a["approver"] in approver_ids
    ]
    with conn.cursor() as cur:
        cur.execute(
            f"SELECT * FROM requisition_lines WHERE requisition_id = %s AND {_LIVE}",
            (requisition_id,),
        )
        lines = list(cur.fetchall())
    ready = requisition.get("status") in ("approved", "fulfilled")
    for line in lines:
        requested = as_int(line.get("quantity_requested"))
        key = line["id"]
        approved = requested
        for signer in signers:
            agreed = signer["quantities"].get(key)
            if agreed is not None and as_int(agreed) < approved:
                approved = as_int(agreed)
        approved = max(0, min(approved, requested)) if ready else 0
        if as_int(line.get("quantity_approved")) != approved:
            _update(
                conn,
                "requisition_lines",
                line["id"],
                {"quantity_approved": approved, "updated_at": now, "updated": now_cursor()},
            )


def requisition_item_totals(conn: Any, requisition_id: str, item_id: str) -> dict[str, int]:
    with conn.cursor() as cur:
        cur.execute(
            f"SELECT COALESCE(SUM(quantity_requested), 0) AS requested, "
            f"COALESCE(SUM(quantity_approved), 0) AS approved, "
            f"COALESCE(SUM(quantity_issued), 0) AS issued "
            f"FROM requisition_lines WHERE requisition_id = %s AND item_id = %s AND {_LIVE}",
            (requisition_id, item_id),
        )
        lines = cur.fetchone()
        cur.execute(
            f"SELECT COALESCE(SUM(quantity), 0) AS issued "
            f"FROM stock_movements WHERE requisition_id = %s AND item_id = %s "
            f"AND type IN ('issue', 'transfer') AND {_LIVE}",
            (requisition_id, item_id),
        )
        movements = cur.fetchone()
    return {
        "requested": as_int(lines["requested"]),
        "approved": as_int(lines["approved"]),
        "issued": as_int(lines["issued"]),
        "movement_issued": as_int(movements["issued"]),
    }


def push_requisition_line(conn, auth, payload, existing):
    school = school_of(auth)
    requisition_id = resolve_relation(conn, "requisitions", payload.get("requisition_id"), school)
    item_id = resolve_relation(conn, "items", payload.get("item_id"), school)
    if not requisition_id:
        raise BadRequest("The requisition has not reached the server yet.")
    if not item_id:
        raise BadRequest("The item has not reached the server yet.")

    parent = _get(conn, "requisitions", requisition_id)
    chained = bool(parent and ap.parse_list(parent.get("approver_ids")))
    if is_staff(auth):
        if not parent or parent.get("requested_by") != auth["id"]:
            raise Forbidden("You can only send your own requests.")
    else:
        issued = as_int(payload.get("quantity_issued"))
        previous_issued = as_int((existing or {}).get("quantity_issued"))
        if issued < previous_issued:
            raise BadRequest("Issued quantities cannot be reduced; record a stock reversal instead.")
        if issued > previous_issued:
            bypass = has_permission(auth, "requisitions.bypass")
            require_requisition_issue_permission(parent, auth)
            limit = as_int(payload.get("quantity_requested")) if bypass else as_int(
                (existing or {}).get("quantity_approved")
            )
            require_issue_quantity_within_limit(issued, limit)
            totals = requisition_item_totals(conn, requisition_id, item_id)
            other_issued = totals["issued"] - previous_issued
            if other_issued + issued > totals["movement_issued"]:
                raise BadRequest("The issued quantity does not match recorded stock movements.")

    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        requisition_id=requisition_id,
        item_id=item_id,
        quantity_requested=as_int(payload.get("quantity_requested")),
        note=text(payload.get("note"), 500),
    )
    if not chained:
        row["quantity_approved"] = as_int(payload.get("quantity_approved"))
    elif not existing:
        row["quantity_approved"] = 0
    if not is_staff(auth):
        row["quantity_issued"] = as_int(payload.get("quantity_issued"))
    _save_with_alias(conn, "requisition_lines", row, payload, existing, school)
    if chained:
        recompute_requisition(conn, requisition_id)
    if parent and parent.get("status") == "approved":
        with conn.cursor() as cur:
            cur.execute(
                f"SELECT COUNT(*) AS total, "
                f"SUM(CASE WHEN quantity_issued >= quantity_approved THEN 1 ELSE 0 END) AS complete "
                f"FROM requisition_lines WHERE requisition_id = %s AND {_LIVE}",
                (requisition_id,),
            )
            completion = cur.fetchone()
        if completion["total"] and completion["total"] == completion["complete"]:
            now = now_text()
            _update(
                conn,
                "requisitions",
                requisition_id,
                {"status": "fulfilled", "fulfilled_at": now, "fulfilled_by": auth["id"], "updated_at": now, "updated": now_cursor()},
            )
    return row["id_effective"]


def push_requisition_approval(conn, auth, payload, existing):
    school = school_of(auth)
    requisition_id = resolve_relation(conn, "requisitions", payload.get("requisition_id"), school)
    if not requisition_id:
        raise BadRequest("The requisition has not reached the server yet.")
    requisition = _get(conn, "requisitions", requisition_id)

    me = local_user_id(auth)
    approver_local = text(payload.get("approver_id"), 64)
    canonical_me = me
    owns = (
        approver_local == me
        or approver_local == auth["id"]
        or canonical_user_local_id(conn, approver_local, school) == canonical_me
    )
    if not owns:
        raise Forbidden("You can only record your own approval.")
    decision = text(payload.get("decision"), 16)
    if decision not in ("approved", "rejected", "override"):
        raise BadRequest("Unknown decision: " + decision)
    approver_ids = [
        canonical_user_local_id(conn, a, school)
        for a in ap.parse_list((requisition or {}).get("approver_ids"))
    ]
    if decision == "override":
        if not has_permission(auth, "requisitions.override"):
            raise Forbidden("Only an administrator can override approvals.")
    elif (
        approver_ids
        and canonical_me not in approver_ids
        and approver_local not in approver_ids
        and not has_permission(auth, "requisitions.override")
    ):
        raise Forbidden("You are not an approver for this request.")

    is_open = bool(requisition and requisition.get("status") == "submitted")
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        requisition_id=requisition_id,
        approver=auth["id"],
        approver_local=canonical_me,
        decision=decision,
        comment=text(payload.get("comment"), 500),
        line_quantities=_dumps(ap.parse_quantities(payload.get("line_quantities"))),
        decided_at=date_text(payload.get("decided_at")) or now_text(),
        received_at=now_text(),
        superseded=1 if (not is_open or as_bool(payload.get("superseded"))) else 0,
    )
    _save_with_alias(conn, "requisition_approvals", row, payload, existing, school)
    if is_open:
        recompute_requisition(conn, requisition_id)
    return row["id_effective"]


def push_stock_take(conn, auth, payload, existing):
    school = school_of(auth)
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        code=text(payload.get("code"), 64),
        store_id=resolve_relation(conn, "stores", payload.get("store_id"), school),
        taken_at=date_text(payload.get("taken_at")),
        created_by=resolve_user(conn, payload.get("created_by"), school, auth["id"]),
        status=text(payload.get("status"), 32) or "draft",
        note=text(payload.get("note"), 500),
        completed_at=date_text(payload.get("completed_at")),
        completed_by=resolve_user(conn, payload.get("completed_by"), school, ""),
    )
    _save_with_alias(conn, "stock_takes", row, payload, existing, school)
    return row["id_effective"]


def push_stock_take_line(conn, auth, payload, existing):
    school = school_of(auth)
    stock_take_id = resolve_relation(conn, "stock_takes", payload.get("stock_take_id"), school)
    item_id = resolve_relation(conn, "items", payload.get("item_id"), school)
    if not stock_take_id:
        raise BadRequest("The stock take has not reached the server yet.")
    if not item_id:
        raise BadRequest("The item has not reached the server yet.")
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        stock_take_id=stock_take_id,
        item_id=item_id,
        system_quantity=as_int(payload.get("system_quantity")),
        counted_quantity=as_int(payload.get("counted_quantity")),
        note=text(payload.get("note"), 500),
    )
    _save_with_alias(conn, "stock_take_lines", row, payload, existing, school)
    return row["id_effective"]


def push_movement(conn, auth, payload, existing):
    school = school_of(auth)
    item_id = resolve_relation(conn, "items", payload.get("item_id"), school)
    store_id = resolve_relation(conn, "stores", payload.get("store_id"), school)
    if not item_id:
        raise BadRequest("The item has not reached the server yet.")
    if not store_id:
        raise BadRequest("The store has not reached the server yet.")
    movement_type = text(payload.get("type"), 32) or "adjustment"
    requested_requisition = text(payload.get("requisition_id"), 64)
    requisition_id = resolve_relation(conn, "requisitions", requested_requisition, school)
    quantity = as_int(payload.get("quantity"))
    if movement_type in ("issue", "transfer") and requested_requisition and not requisition_id:
        raise BadRequest("The requisition has not reached the server yet.")
    if movement_type in ("issue", "transfer") and requisition_id:
        parent = _get(conn, "requisitions", requisition_id)
        bypass = has_permission(auth, "requisitions.bypass")
        if not parent:
            raise BadRequest("The requisition has not reached the server yet.")
        require_requisition_issue_permission(parent, auth)
        totals = requisition_item_totals(conn, requisition_id, item_id)
        previously_moved = totals["movement_issued"]
        if (
            existing
            and existing.get("requisition_id") == requisition_id
            and existing.get("item_id") == item_id
            and existing.get("type") in ("issue", "transfer")
        ):
            previously_moved -= as_int(existing.get("quantity"))
        limit = totals["requested"] if bypass else totals["approved"]
        if quantity <= 0:
            raise BadRequest("The movement quantity must be greater than zero.")
        if previously_moved + quantity > limit:
            raise BadRequest("The movement exceeds the requisition quantity limit.")
    row = _common(payload, school)
    row.update(
        id=text(payload.get("id"), 64),
        item_id=item_id,
        store_id=store_id,
        type=movement_type,
        quantity=quantity,
        unit_cost=as_float(payload.get("unit_cost")),
        occurred_at=date_text(payload.get("occurred_at")) or now_text(),
        reference=text(payload.get("reference"), 96),
        lot_number=text(payload.get("lot_number"), 96),
        supplier_id=resolve_relation(conn, "suppliers", payload.get("supplier_id"), school),
        requisition_id=requisition_id,
        destination_store_id=resolve_relation(
            conn, "stores", payload.get("destination_store_id"), school
        ),
        note=text(payload.get("note"), 500),
        created_by=resolve_user(conn, payload.get("created_by"), school, auth["id"]),
        approved_by=resolve_user(conn, payload.get("approved_by"), school, ""),
        approved_at=date_text(payload.get("approved_at")),
    )
    _save_with_alias(conn, "stock_movements", row, payload, existing, school)
    return row["id_effective"]


PUSHERS = {
    "categories": push_category,
    "stores": push_store,
    "suppliers": push_supplier,
    "items": push_item,
    "roles": push_role,
    "users": push_user,
    "requisitions": push_requisition,
    "requisition_lines": push_requisition_line,
    "stock_takes": push_stock_take,
    "stock_take_lines": push_stock_take_line,
    "stock_movements": push_movement,
    "departments": push_department,
    "department_approvers": push_department_approver,
    "requisition_approvals": push_requisition_approval,
}


# --------------------------------------------------------------------------- #
# Small query helpers
# --------------------------------------------------------------------------- #


def _first(conn: Any, entity: str, where: str, params: tuple) -> dict | None:
    with conn.cursor() as cur:
        cur.execute(f"SELECT * FROM `{entity}` WHERE {where} LIMIT 1", params)
        return cur.fetchone()


def _count(conn: Any, entity: str, where: str, params: tuple) -> int:
    with conn.cursor() as cur:
        cur.execute(f"SELECT COUNT(*) AS n FROM `{entity}` WHERE {where}", params)
        return int(cur.fetchone()["n"])


def _save_with_alias(conn, entity, row, payload, existing, school) -> None:
    """Persist ``row``, adopting an existing-by-code row's id when they differ.

    When a second install pushes master data under a fresh UUID but its
    ``code`` already matches a row another install created, the write is merged
    into the surviving row and the loser's UUID is aliased to it. The surviving
    id is stashed on ``row["id_effective"]`` for the caller to return.
    """
    incoming = row["id"]
    effective = incoming
    if existing:
        effective = existing[_pk(entity)]
        if effective != incoming:
            _record_alias(conn, entity, incoming, effective, school)
        row["id"] = effective
    _save(conn, entity, row)
    row["id_effective"] = effective


# --------------------------------------------------------------------------- #
# Push entry point
# --------------------------------------------------------------------------- #


def push_one(conn: Any, auth: dict, entity: str, payload: dict, operation: str) -> str | None:
    if entity not in SYNC_ENTITIES:
        raise BadRequest("Unknown entity: " + entity)
    # Staff may also update their own profile; push_user checks ownership.
    if (
        is_staff(auth)
        and not STAFF_PUSH.get(entity)
        and not (entity == "users" and operation != "delete")
    ):
        raise Forbidden("Your account can only send requests.")
    if (
        operation == "delete"
        and entity in ("departments", "department_approvers")
        and not has_permission(auth, "departments.manage")
    ):
        raise Forbidden("Only an administrator can change departments.")
    needs = DELETE_PERMISSIONS.get(entity) if operation == "delete" else WRITE_PERMISSIONS.get(entity)
    if needs and not any(has_permission(auth, code) for code in needs):
        raise Forbidden("Your role does not allow changing " + entity.replace("_", " ") + ".")

    client_id = text(payload.get("id"), 64)
    if not client_id:
        raise BadRequest("The record has no id.")

    school = school_of(auth)
    existing = _get(conn, entity, canonical_id(conn, entity, client_id)) or _get_by_code(
        conn, entity, payload.get("code"), school
    )
    now = now_text()

    if operation == "delete":
        if not existing:
            return None
        pk = _pk(entity)
        changes = {
            "deleted_at": date_text(payload.get("deleted_at")) or now,
            "updated_at": now,
            "updated": now_cursor(),
        }
        if entity == "users":
            changes["status"] = "revoked"
            changes["is_active"] = 0
        _update(conn, entity, existing[pk], changes)
        return existing[pk]

    pusher = PUSHERS.get(entity)
    if not pusher:
        raise BadRequest("Unknown entity: " + entity)
    return pusher(conn, auth, payload, existing)


# --------------------------------------------------------------------------- #
# Pull shaping
# --------------------------------------------------------------------------- #


def _pull_common(record: dict) -> dict[str, Any]:
    return {
        "id": record.get("id") or record.get("record_id"),
        "created_at": record.get("created_at") or "",
        "updated_at": record.get("updated_at") or "",
        # null, not "": a blank string reads as "deleted" on the device.
        "deleted_at": record.get("deleted_at") or None,
    }


def pull_category(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        description=record.get("description"),
        icon_name=record.get("icon_name"),
        is_active=as_bool(record.get("is_active")),
    )
    return out


def pull_store(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        location=record.get("location"),
        custodian=record.get("custodian"),
        is_default=as_bool(record.get("is_default")),
    )
    return out


def pull_supplier(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        tin=record.get("tin"),
        contact_person=record.get("contact_person"),
        phone=record.get("phone"),
        email=record.get("email"),
        address=record.get("address"),
        category=record.get("category"),
        is_active=as_bool(record.get("is_active")),
        notes=record.get("notes"),
    )
    return out


def pull_item(conn, record, schema, auth):
    out = _pull_common(record)
    if schema >= SCHEMA_APPROVALS:
        out["department_id"] = record.get("department_id") or None
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        category_id=record.get("category_id"),
        description=record.get("description"),
        barcode=record.get("barcode"),
        supplier_id=record.get("supplier_id"),
        unit=record.get("unit"),
        reorder_level=as_int(record.get("reorder_level")),
        reorder_quantity=as_int(record.get("reorder_quantity")),
        # Staff never see what the school pays.
        unit_cost=0 if is_staff(auth) else as_float(record.get("unit_cost")),
        is_active=as_bool(record.get("is_active")),
    )
    return out


def pull_role(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        description=record.get("description"),
        permissions=ap.parse_list(record.get("permissions")),
        is_system=as_bool(record.get("is_system")),
    )
    return out


def pull_user(conn, record, schema, auth):
    role_code = record.get("role") or "viewer"
    role = role_record_for(conn, role_code, record.get("school_code") or "")
    out = _pull_common(record)
    out["id"] = record["record_id"]
    out.update(
        username=record.get("username") or record.get("email"),
        full_name=record.get("full_name"),
        role_id=(role.get("id") if role else None) or ("role_" + role_code),
        email=record.get("email"),
        phone=record.get("phone"),
        department=record.get("department"),
        is_active=as_bool(record.get("is_active")) and record.get("status") == "active",
        must_change_password=as_bool(record.get("must_change_password")),
        last_login_at=_dt_text(record.get("last_login_at")),
        job_title=record.get("job_title"),
        signature=record.get("signature") or None,
    )
    return out


def pull_requisition(conn, record, schema, auth):
    out = _pull_common(record)
    if schema >= SCHEMA_APPROVALS:
        seen: list[str] = []
        for a in ap.parse_list(record.get("approver_ids")):
            canonical = canonical_user_local_id(conn, a, record.get("school_code") or "")
            if canonical and canonical not in seen:
                seen.append(canonical)
        out["department_id"] = record.get("department_id") or None
        out["approver_ids"] = _dumps(seen)
        out["approvals_required"] = as_int(record.get("approvals_required"))
        out["ready_at"] = record.get("ready_at") or None
        out["override_by"] = record.get("override_by") or None
        out["override_reason"] = record.get("override_reason")
        out["issued_without_approval"] = 1 if as_bool(record.get("issued_without_approval")) else 0
        out["stock_flag"] = record.get("stock_flag")
    out.update(
        code=record.get("code"),
        department=record.get("department"),
        requested_by=record.get("requested_by"),
        requested_at=record.get("requested_at"),
        status=record.get("status"),
        purpose=record.get("purpose"),
        store_id=record.get("store_id"),
        approved_by=record.get("approved_by"),
        approved_at=record.get("approved_at"),
        rejection_reason=record.get("rejection_reason"),
        fulfilled_at=record.get("fulfilled_at"),
        fulfilled_by=record.get("fulfilled_by"),
    )
    return out


def pull_requisition_line(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        requisition_id=record.get("requisition_id"),
        item_id=record.get("item_id"),
        quantity_requested=as_int(record.get("quantity_requested")),
        quantity_approved=as_int(record.get("quantity_approved")),
        quantity_issued=as_int(record.get("quantity_issued")),
        note=record.get("note"),
    )
    return out


def pull_stock_take(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        store_id=record.get("store_id"),
        taken_at=record.get("taken_at"),
        created_by=record.get("created_by"),
        status=record.get("status"),
        note=record.get("note"),
        completed_at=record.get("completed_at"),
        completed_by=record.get("completed_by"),
    )
    return out


def pull_stock_take_line(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        stock_take_id=record.get("stock_take_id"),
        item_id=record.get("item_id"),
        system_quantity=as_int(record.get("system_quantity")),
        counted_quantity=as_int(record.get("counted_quantity")),
        note=record.get("note"),
    )
    return out


def pull_movement(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        type=record.get("type"),
        item_id=record.get("item_id"),
        store_id=record.get("store_id"),
        quantity=as_int(record.get("quantity")),
        unit_cost=as_float(record.get("unit_cost")),
        occurred_at=record.get("occurred_at"),
        reference=record.get("reference"),
        lot_number=record.get("lot_number"),
        supplier_id=record.get("supplier_id"),
        requisition_id=record.get("requisition_id"),
        destination_store_id=record.get("destination_store_id"),
        note=record.get("note"),
        created_by=record.get("created_by"),
        approved_by=record.get("approved_by"),
        approved_at=record.get("approved_at"),
        document_path="",
    )
    return out


def pull_department(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        code=record.get("code"),
        name=record.get("name"),
        description=record.get("description"),
        approvals_required=as_int(record.get("approvals_required")),
        max_approvers=as_int(record.get("max_approvers")) or 5,
        is_active=1 if as_bool(record.get("is_active")) else 0,
    )
    return out


def pull_department_approver(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        department_id=record.get("department_id"),
        user_id=record.get("user_id") or record.get("user_local"),
        position=as_int(record.get("position")),
        assigned_by=record.get("assigned_by"),
        sign_label=record.get("sign_label"),
        title=record.get("title"),
    )
    return out


def pull_requisition_approval(conn, record, schema, auth):
    out = _pull_common(record)
    out.update(
        requisition_id=record.get("requisition_id"),
        approver_id=record.get("approver") or record.get("approver_local"),
        decision=record.get("decision"),
        comment=record.get("comment"),
        line_quantities=_dumps(ap.parse_quantities(record.get("line_quantities"))),
        decided_at=record.get("decided_at") or record.get("received_at"),
        superseded=1 if as_bool(record.get("superseded")) else 0,
    )
    return out


PULLERS = {
    "categories": pull_category,
    "stores": pull_store,
    "suppliers": pull_supplier,
    "items": pull_item,
    "roles": pull_role,
    "users": pull_user,
    "requisitions": pull_requisition,
    "requisition_lines": pull_requisition_line,
    "stock_takes": pull_stock_take,
    "stock_take_lines": pull_stock_take_line,
    "stock_movements": pull_movement,
    "departments": pull_department,
    "department_approvers": pull_department_approver,
    "requisition_approvals": pull_requisition_approval,
}


def _dt_text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, datetime):
        return value.replace(tzinfo=None).isoformat()
    return str(value)


# --------------------------------------------------------------------------- #
# Pull entry point
# --------------------------------------------------------------------------- #


def _cursor_of(record: dict) -> str:
    updated = record.get("updated")
    stamp = _dt_text(updated)
    return f"{stamp}|{record['id'] if 'id' in record else record.get('record_id', '')}"


def _parse_cursor(cursor: str) -> tuple[datetime | None, str]:
    raw = text(cursor, 128)
    if not raw:
        return None, ""
    at = raw.rfind("|")
    if at < 0:
        stamp, rid = raw, ""
    else:
        stamp, rid = raw[:at], raw[at + 1 :]
    try:
        parsed = datetime.fromisoformat(stamp) if stamp else None
    except ValueError:
        parsed = None
    if parsed is not None and parsed.tzinfo is not None:
        parsed = parsed.astimezone(timezone.utc).replace(tzinfo=None)
    return parsed, rid


def _row_id(record: dict) -> str:
    return record.get("id") or record.get("record_id") or ""


def _pull_entity(conn, auth, entity, since_dt, since_id, limit, schema):
    school = school_of(auth)
    puller = PULLERS.get(entity)
    if not puller:
        return []
    if is_staff(auth) and not STAFF_PULL.get(entity):
        return []

    if entity == "roles":
        where = "(school_code = '' OR school_code = %s)"
        params: list[Any] = [school]
    else:
        where = "school_code = %s"
        params = [school]
    if since_dt is not None:
        where += " AND updated >= %s"
        params.append(since_dt)
    if is_staff(auth):
        if entity == "requisitions":
            where += " AND requested_by = %s"
            params.append(auth["id"])
        elif entity in ("requisition_lines", "requisition_approvals"):
            where += (
                " AND requisition_id IN (SELECT id FROM requisitions WHERE requested_by = %s)"
            )
            params.append(auth["id"])
        elif entity == "users":
            where += f" AND `{_pk(entity)}` = %s"
            params.append(auth["id"])

    params.append(limit + 1)
    with conn.cursor() as cur:
        cur.execute(
            f"SELECT * FROM `{entity}` WHERE {where} ORDER BY updated, `{_pk(entity)}` LIMIT %s",
            params,
        )
        records = list(cur.fetchall())

    out = []
    for record in records:
        if since_dt is not None and record.get("updated") == since_dt and since_id:
            if _row_id(record) <= since_id:
                continue
        out.append(record)
    return out[:limit]


def pull_all(conn, auth, entities, cursor, limit, schema):
    since_dt, since_id = _parse_cursor(cursor)
    schema = as_int(schema)
    wanted = [e for e in (entities or SYNC_ENTITIES) if e in SYNC_ENTITIES]
    collected = []
    for entity in wanted:
        for record in _pull_entity(conn, auth, entity, since_dt, since_id, limit, schema):
            collected.append((entity, record))

    def _key(item):
        record = item[1]
        return (_dt_text(record.get("updated")), _row_id(record))

    collected.sort(key=_key)
    page = collected[:limit]
    has_more = len(collected) > limit

    rows_by_entity: dict[str, list] = {}
    last = None
    for entity, record in page:
        rows_by_entity.setdefault(entity, []).append(
            PULLERS[entity](conn, record, schema, auth)
        )
        last = record

    next_cursor = _cursor_of(last) if last else (cursor or "")
    return {"records": rows_by_entity, "cursor": next_cursor, "hasMore": has_more}


# --------------------------------------------------------------------------- #
# Devices
# --------------------------------------------------------------------------- #


def touch_device(conn, auth, install_id, machine_id, label, app_version, pulling) -> None:
    install_id = text(install_id, 64)
    if not install_id:
        return
    school = school_of(auth)
    device = _first(
        conn,
        "sync_devices",
        "install_id = %s AND school_code = %s",
        (install_id, school),
    )
    now = now_text()
    if not device:
        import uuid

        _save(
            conn,
            "sync_devices",
            {
                "id": str(uuid.uuid4()),
                "school_code": school,
                "install_id": install_id,
                "machine_id": text(machine_id, 96),
                "device_label": text(label, 96),
                "app_version": text(app_version, 32),
                "last_seen_at": now,
                "last_pull_at": now if pulling else "",
                "created_at": now,
            },
        )
        return
    changes = {
        "machine_id": text(machine_id, 96) or device.get("machine_id") or "",
        "device_label": text(label, 96) or device.get("device_label") or "",
        "app_version": text(app_version, 32) or device.get("app_version") or "",
        "last_seen_at": now,
    }
    if pulling:
        changes["last_pull_at"] = now
    _update(conn, "sync_devices", device["id"], changes)
