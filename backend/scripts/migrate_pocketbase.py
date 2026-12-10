#!/usr/bin/env python3
"""One-time migration of Kontaa school records from PocketBase into MySQL.

Run this immediately before flipping the app's base URL from PocketBase to the
Python backend. It reads every collection from PocketBase as a superuser and
writes the records straight into the relational tables the sync engine serves,
keyed by the app's own UUIDs (PocketBase's ``client_id``) so offline devices
keep syncing exactly as before (same ids, no duplicates).

This migrates the school, user, role, inventory, requisition, approval, and
stock records listed in ``ORDER``. It does not migrate PocketBase superusers,
admin audit records, PocketBase auth sessions, or PocketBase-only licensing
state. Migrated users must set a new password because PocketBase bcrypt hashes
are not portable to the backend's PBKDF2 format.

This is a *faithful data load*, not a replay of live sync: it writes each
record's real stored values (status, approvals, soft-deletes, signatures)
directly, mapping every PocketBase relation id to the target row's UUID. It
deliberately does NOT go through the engine's ``push_*`` writers, because those
enforce live authorisation (you-may-only-record-your-own-approval, admins-only
staff edits, email-uniqueness collapsing) that is correct for a device sync but
wrong for a bulk migration.

Usage
-----
    python -m scripts.migrate_pocketbase --dry-run   # connect + count only
    python -m scripts.migrate_pocketbase             # real load into MYSQL_*
    python -m scripts.migrate_pocketbase --truncate  # empty target tables first

Environment: PB_URL + PB_ADMIN_TOKEN (or PB_ADMIN_EMAIL/PB_ADMIN_PASSWORD) and
the MYSQL_* settings the backend already uses.
"""

from __future__ import annotations

import argparse
import json
import logging
import sys
from datetime import datetime
from typing import Any

from app import db, pocketbase
from app.sync import engine
from app.sync.engine import as_bool, as_float, as_int, date_text, now_cursor, text

log = logging.getLogger("migrate_pb")

# Dependency order: parents before children, so relations resolve.
ORDER = [
    "schools",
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
]

# Tables the load writes into (excludes schools/users, handled specially).
_ENTITY_TABLES = [
    "roles", "categories", "departments", "stores", "suppliers", "items",
    "department_approvers", "requisitions", "requisition_lines",
    "requisition_approvals", "stock_takes", "stock_take_lines", "stock_movements",
]


def _local_id(entity: str, record: dict) -> str:
    """The app's own id for a PocketBase record."""
    client_id = str(record.get("client_id") or "").strip()
    if client_id:
        return client_id
    if entity == "roles":
        code = str(record.get("code") or "").strip()
        if code:
            return "role_" + code
    return str(record.get("id") or "")


def _mysql_dt(value: Any) -> datetime | None:
    """A PocketBase timestamp ('YYYY-MM-DD HH:MM:SS.fffZ') as a MySQL datetime."""
    s = text(value)
    if not s:
        return None
    s = s.replace("T", " ").strip().rstrip("Z").strip()
    try:
        return datetime.fromisoformat(s)
    except ValueError:
        return None


def _page(client: pocketbase.PocketBaseClient, name: str, page: int, per_page: int) -> dict:
    resp = client._admin(
        "GET",
        f"/api/collections/{name}/records",
        params={"page": page, "perPage": per_page, "skipTotal": "false"},
    )
    return client._json(resp, f"list {name}")


def _all_records(client: pocketbase.PocketBaseClient, name: str) -> list[dict]:
    out: list[dict] = []
    page = 1
    while True:
        data = _page(client, name, page, 200)
        items = data.get("items") or []
        out.extend(items)
        total_pages = int(data.get("totalPages") or 1)
        if page >= total_pages or not items:
            break
        page += 1
    return out


def _collect(client: pocketbase.PocketBaseClient) -> dict[str, list[dict]]:
    records: dict[str, list[dict]] = {}
    for name in ORDER:
        try:
            records[name] = _all_records(client, name)
        except pocketbase.PocketBaseError as exc:
            raise RuntimeError(
                f"Could not read the required PocketBase collection {name!r}; "
                "migration stopped before writing to MySQL."
            ) from exc
    return records


def _build_maps(records: dict[str, list[dict]]) -> tuple[dict, dict]:
    """``id_map[entity][pb_id or client_id] = local_id`` and school code map.

    Both the PocketBase record id and its client_id resolve to the local id, so
    a relation stored either way (PB keeps them as record ids; a few carry the
    app UUID) still resolves.
    """
    id_map: dict[str, dict[str, str]] = {}
    for entity, rows in records.items():
        m: dict[str, str] = {}
        for r in rows:
            local = _local_id(entity, r)
            if r.get("id"):
                m[str(r["id"])] = local
            if r.get("client_id"):
                m[str(r["client_id"])] = local
            m[local] = local
        id_map[entity] = m
    school_code: dict[str, str] = {}
    for r in records.get("schools", []):
        code = str(r.get("code") or r.get("client_id") or r.get("id") or "").strip()
        if r.get("id"):
            school_code[str(r["id"])] = code
        if r.get("client_id"):
            school_code[str(r["client_id"])] = code
        if code:
            school_code[code] = code
    return id_map, school_code


def _rel(id_map: dict, entity: str, pb_value: Any) -> str:
    """Resolve a PocketBase relation value to the target row's local id."""
    pb_id = pocketbase.relation_id(pb_value)
    if not pb_id:
        return ""
    local_id = id_map.get(entity, {}).get(str(pb_id))
    if not local_id:
        raise ValueError(f"Unresolved {entity} relation {pb_id!r}; migration would lose a link.")
    return local_id


def _rel_list(id_map: dict, entity: str, raw: Any) -> list[str]:
    """Map a list (or JSON-encoded list) of relation ids to local ids."""
    values = raw
    if isinstance(raw, str):
        try:
            values = json.loads(raw) if raw.strip() else []
        except json.JSONDecodeError:
            values = [raw]
    out: list[str] = []
    for v in values or []:
        local = id_map.get(entity, {}).get(str(v))
        if not local:
            raise ValueError(
                f"Unresolved {entity} relation {str(v)!r}; migration would lose a link."
            )
        out.append(local)
    return out


def _school_for(record: dict, school_codes: dict[str, str]) -> str:
    school_id = pocketbase.relation_id(record.get("school"))
    if not school_id:
        return ""
    school = school_codes.get(school_id)
    if not school:
        raise ValueError(
            f"Unresolved school relation {school_id!r}; migration would lose its tenant."
        )
    return school


def _upsert_school(conn: Any, code: str, name: str) -> None:
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO schools (code, name, created_at) VALUES (%s, %s, %s) "
            "ON DUPLICATE KEY UPDATE name = VALUES(name)",
            (code.strip(), name.strip(), now_cursor()),
        )


def _common(r: dict, school: str) -> dict:
    return {
        "school_code": school or "",
        "created_at": date_text(r.get("created_at") or r.get("created")),
        "updated_at": date_text(r.get("updated_at") or r.get("updated")),
        "deleted_at": date_text(r.get("deleted_at")) or None,
        "updated": now_cursor(),
    }


# Tables that carry a `code` column (unique per school).
_CODE_TABLES = {"roles", "categories", "departments", "stores", "suppliers",
                "items", "requisitions", "stock_takes"}


def _row_for(entity: str, r: dict, id_map: dict, school: str) -> dict:
    """The exact relational-table row for a PocketBase record (faithful)."""
    row = {"id": _local_id(entity, r)}
    if entity in _CODE_TABLES:
        row["code"] = text(r.get("code"), 64)
    row.update(_common(r, school))

    if entity == "roles":
        row.update(
            name=text(r.get("name"), 96),
            description=text(r.get("description"), 255),
            is_system=1 if as_bool(r.get("is_system")) else 0,
            permissions=_perm_json(r.get("permissions")),
        )
    elif entity == "categories":
        row.update(
            name=text(r.get("name"), 191), description=text(r.get("description"), 500),
            icon_name=text(r.get("icon_name"), 64),
            is_active=1 if as_bool(r.get("is_active")) else 0,
        )
    elif entity == "departments":
        row.update(
            name=text(r.get("name"), 191), description=text(r.get("description"), 500),
            approvals_required=max(0, as_int(r.get("approvals_required"))),
            max_approvers=max(1, as_int(r.get("max_approvers")) or 5),
            is_active=1 if as_bool(r.get("is_active")) else 0,
        )
    elif entity == "stores":
        row.update(
            name=text(r.get("name"), 191), location=text(r.get("location"), 191),
            custodian=text(r.get("custodian"), 191),
            is_default=1 if as_bool(r.get("is_default")) else 0,
        )
    elif entity == "suppliers":
        row.update(
            name=text(r.get("name"), 191), tin=text(r.get("tin"), 64),
            contact_person=text(r.get("contact_person"), 191), phone=text(r.get("phone"), 32),
            email=text(r.get("email"), 191), address=text(r.get("address"), 255),
            category=text(r.get("category"), 96),
            is_active=1 if as_bool(r.get("is_active")) else 0,
            notes=text(r.get("notes"), 500),
        )
    elif entity == "items":
        row.update(
            category_id=_rel(id_map, "categories", r.get("category")),
            supplier_id=_rel(id_map, "suppliers", r.get("supplier")),
            department_id=_rel(id_map, "departments", r.get("department")),
            name=text(r.get("name"), 191), description=text(r.get("description"), 500),
            barcode=text(r.get("barcode"), 64), unit=text(r.get("unit"), 32) or "piece",
            reorder_level=max(0, as_int(r.get("reorder_level"))),
            reorder_quantity=max(0, as_int(r.get("reorder_quantity"))),
            unit_cost=round(as_float(r.get("unit_cost")), 2),
            is_active=1 if as_bool(r.get("is_active")) else 0,
        )
    elif entity == "department_approvers":
        user_local = _rel(id_map, "users", r.get("user")) or text(r.get("user_local"), 64)
        row.update(
            department_id=_rel(id_map, "departments", r.get("department")),
            user_id=user_local, user_local=user_local,
            position=max(0, as_int(r.get("position"))),
            assigned_by=_rel(id_map, "users", r.get("assigned_by")),
            sign_label=text(r.get("sign_label"), 64), title=text(r.get("title"), 96),
        )
    elif entity == "requisitions":
        row.update(
            department=text(r.get("department"), 96),
            department_id=_rel(id_map, "departments", r.get("department_ref")),
            requested_by=_rel(id_map, "users", r.get("requested_by")),
            requested_at=date_text(r.get("requested_at")),
            status=text(r.get("status"), 32) or "draft",
            purpose=text(r.get("purpose"), 500),
            store_id=_rel(id_map, "stores", r.get("store")),
            approved_by=_rel(id_map, "users", r.get("approved_by")),
            approved_at=date_text(r.get("approved_at")),
            rejection_reason=text(r.get("rejection_reason"), 500),
            fulfilled_at=date_text(r.get("fulfilled_at")),
            fulfilled_by=_rel(id_map, "users", r.get("fulfilled_by")),
            approver_ids=json.dumps(_rel_list(id_map, "users", r.get("approver_ids")),
                                    separators=(",", ":")),
            approvals_required=max(0, as_int(r.get("approvals_required"))),
            ready_at=date_text(r.get("ready_at")),
            override_by=_rel(id_map, "users", r.get("override_by")),
            override_reason=text(r.get("override_reason"), 500),
            issued_without_approval=1 if as_bool(r.get("issued_without_approval")) else 0,
            stock_flag=text(r.get("stock_flag"), 32),
        )
    elif entity == "requisition_lines":
        row.update(
            requisition_id=_rel(id_map, "requisitions", r.get("requisition")),
            item_id=_rel(id_map, "items", r.get("item")),
            quantity_requested=max(0, as_int(r.get("quantity_requested"))),
            quantity_approved=max(0, as_int(r.get("quantity_approved"))),
            quantity_issued=max(0, as_int(r.get("quantity_issued"))),
            note=text(r.get("note"), 500),
        )
    elif entity == "requisition_approvals":
        approver = _rel(id_map, "users", r.get("approver")) or text(r.get("approver_local"), 64)
        row.update(
            requisition_id=_rel(id_map, "requisitions", r.get("requisition")),
            approver=approver, approver_local=approver,
            decision=text(r.get("decision"), 16), comment=text(r.get("comment"), 500),
            line_quantities=_lq_json(r.get("line_quantities")),
            decided_at=date_text(r.get("decided_at")),
            received_at=date_text(r.get("received_at")),
            superseded=1 if as_bool(r.get("superseded")) else 0,
        )
    elif entity == "stock_takes":
        row.update(
            store_id=_rel(id_map, "stores", r.get("store")),
            taken_at=date_text(r.get("taken_at")),
            created_by=_rel(id_map, "users", r.get("created_by")),
            status=text(r.get("status"), 32) or "draft", note=text(r.get("note"), 500),
            completed_at=date_text(r.get("completed_at")),
            completed_by=_rel(id_map, "users", r.get("completed_by")),
        )
    elif entity == "stock_take_lines":
        row.update(
            stock_take_id=_rel(id_map, "stock_takes", r.get("stock_take")),
            item_id=_rel(id_map, "items", r.get("item")),
            system_quantity=as_int(r.get("system_quantity")),
            counted_quantity=as_int(r.get("counted_quantity")),
            note=text(r.get("note"), 500),
        )
    elif entity == "stock_movements":
        row.update(
            item_id=_rel(id_map, "items", r.get("item")),
            store_id=_rel(id_map, "stores", r.get("store")),
            type=text(r.get("type"), 32) or "adjustment",
            quantity=as_int(r.get("quantity")),
            unit_cost=round(as_float(r.get("unit_cost")), 2),
            occurred_at=date_text(r.get("occurred_at")),
            reference=text(r.get("reference"), 96), lot_number=text(r.get("lot_number"), 96),
            supplier_id=_rel(id_map, "suppliers", r.get("supplier")),
            requisition_id=_rel(id_map, "requisitions", r.get("requisition")),
            destination_store_id=_rel(id_map, "stores", r.get("destination_store")),
            note=text(r.get("note"), 500),
            created_by=_rel(id_map, "users", r.get("created_by")),
            approved_by=_rel(id_map, "users", r.get("approved_by")),
            approved_at=date_text(r.get("approved_at")),
        )
    return row


def _perm_json(value: Any) -> str:
    """Role/user permissions as a compact JSON array string."""
    if isinstance(value, list):
        return json.dumps([str(p) for p in value], separators=(",", ":"))
    s = text(value)
    if not s:
        return "[]"
    try:
        return json.dumps([str(p) for p in json.loads(s)], separators=(",", ":"))
    except json.JSONDecodeError:
        return "[]"


def _lq_json(value: Any) -> str:
    """line_quantities: keyed by requisition-line UUID (already the local id)."""
    if isinstance(value, (dict, list)):
        return json.dumps(value, separators=(",", ":"))
    s = text(value)
    if not s:
        return "{}"
    try:
        return json.dumps(json.loads(s), separators=(",", ":"))
    except json.JSONDecodeError:
        return "{}"


def _user_row(r: dict, id_map: dict, school: str) -> dict:
    local = _local_id("users", r)
    status = text(r.get("status"), 16) or ("active" if as_bool(r.get("is_active")) else "suspended")
    active = status == "active" if r.get("status") else as_bool(r.get("is_active"))
    row = {
        "record_id": local,
        "install_id": text(r.get("install_id"), 64),
        "school_code": school or "",
        "email": text(r.get("email"), 255).lower(),
        "username": text(r.get("username"), 255).lower() or text(r.get("email"), 255).lower(),
        "full_name": text(r.get("full_name") or r.get("name"), 255),
        "role": text(r.get("role"), 64),
        "phone": text(r.get("phone"), 64),
        "department": text(r.get("department"), 128),
        "is_active": 1 if active else 0,
        "must_change_password": 1,  # bcrypt not portable -> email reset on first login
        "last_login_at": _mysql_dt(r.get("last_login_at")),
        "synced_at": now_cursor(),
        "status": status,
        "verified": 1 if as_bool(r.get("verified")) else 0,
        "job_title": text(r.get("job_title"), 96),
        "permissions": _perm_json(r.get("permissions")),
        "allow_multiple_sessions": 1 if as_bool(r.get("allow_multiple_sessions")) else 0,
        "created_at": date_text(r.get("created_at") or r.get("created")),
        "updated_at": date_text(r.get("updated_at") or r.get("updated")),
        "deleted_at": date_text(r.get("deleted_at")) or None,
        "updated": now_cursor(),
        "client_id": local,
    }
    sig = r.get("signature")
    if sig:
        row["signature"] = str(sig)
    return row


def _school_extras(r: dict) -> dict:
    return {
        "logo": str(r.get("logo")) if r.get("logo") else None,
        "district": text(r.get("district"), 96),
        "sector": text(r.get("sector"), 96),
        "cell": text(r.get("cell"), 96),
        "village": text(r.get("village"), 96),
        "phone": text(r.get("phone"), 32),
        "email": text(r.get("email"), 191),
        "updated": now_cursor(),
    }


def _truncate(conn: Any) -> None:
    with conn.cursor() as cur:
        cur.execute("SET FOREIGN_KEY_CHECKS=0")
        for t in _ENTITY_TABLES:
            cur.execute(f"DELETE FROM `{t}`")
        cur.execute("DELETE FROM users")
        cur.execute("DELETE FROM sync_aliases")
        cur.execute("SET FOREIGN_KEY_CHECKS=1")


def migrate(dry_run: bool, truncate: bool) -> int:
    if not pocketbase.enabled():
        log.error("PocketBase is not configured (set PB_URL and admin credentials).")
        return 2
    if not dry_run and not db.enabled():
        log.error("MySQL is not configured (set MYSQL_*).")
        return 2

    client = pocketbase.client()
    log.info("Reading all collections from %s ...", client.base_url)
    try:
        records = _collect(client)
    except RuntimeError as exc:
        log.error("%s", exc)
        return 1
    counts = {name: len(rows) for name, rows in records.items()}
    log.info("PocketBase record counts: %s", counts)

    if dry_run:
        log.info("Dry run: nothing written. Totals above should match PocketBase.")
        return 0

    if not db.ensure_schema():
        log.error("MySQL schema could not be prepared; migration stopped.")
        return 2
    id_map, school_code = _build_maps(records)

    with db.connection() as conn:
        conn.begin()
        if truncate:
            _truncate(conn)
            log.info("Truncated target tables.")

        # Schools: base mirror + letterhead extras.
        for r in records.get("schools", []):
            code = (
                school_code.get(str(r.get("id")))
                or school_code.get(str(r.get("client_id") or ""))
                or ""
            )
            if not code:
                raise ValueError(
                    f"School record {r.get('id')!r} has no stable school code; migration stopped."
                )
            _upsert_school(conn, code, str(r.get("name") or code))
            extras = _school_extras(r)
            sets = ", ".join(f"`{c}` = %s" for c in extras)
            with conn.cursor() as cur:
                cur.execute(
                    f"UPDATE schools SET {sets} WHERE code = %s",
                    list(extras.values()) + [code],
                )

        written: dict[str, int] = {}
        failed: dict[str, int] = {}

        # Users.
        ok = bad = 0
        for r in records.get("users", []):
            try:
                school = _school_for(r, school_code)
                engine._save(conn, "users", _user_row(r, id_map, school))
                ok += 1
            except Exception as exc:
                bad += 1
                log.warning("  users %s failed: %s", r.get("id"), exc)
        written["users"], failed["users"] = ok, bad
        log.info("loaded %-22s %d/%d", "users", ok, counts.get("users", 0))

        # Entity tables.
        for entity in _ENTITY_TABLES:
            ok = bad = 0
            for r in records.get(entity, []):
                try:
                    school = _school_for(r, school_code)
                    if entity == "roles" and (as_bool(r.get("is_system")) or not school):
                        school = ""  # shared/system roles are global
                    engine._save(conn, entity, _row_for(entity, r, id_map, school))
                    ok += 1
                except Exception as exc:
                    bad += 1
                    log.warning("  %s %s failed: %s", entity, r.get("id"), exc)
            written[entity], failed[entity] = ok, bad
            log.info("loaded %-22s %d/%d", entity, ok, counts.get(entity, 0))

        total_failed = sum(failed.values())
        if total_failed:
            conn.rollback()
            log.error(
                "Migration aborted and rolled back: %d records could not be mapped or written (%s).",
                total_failed,
                {k: v for k, v in failed.items() if v},
            )
            return 1
        conn.commit()

    log.info("Done. Written: %s", written)
    log.info("No failures. Every collected record migrated.")
    return 0


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true",
                        help="Connect and count only; write nothing.")
    parser.add_argument("--truncate", action="store_true",
                        help="Empty the target tables before loading.")
    args = parser.parse_args()
    return migrate(args.dry_run, args.truncate)


if __name__ == "__main__":
    sys.exit(main())
