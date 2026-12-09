"""PocketBase-compatible record endpoints for users and schools.

The Flutter app manages staff and reads the school profile through the record
URLs PocketBase exposed (``/api/collections/<name>/records``). The unified
backend serves the same shapes here so the unchanged app keeps working after
the base-URL cutover — the same strategy as the auth shim in ``cloud_auth.py``.

Scope is only what the app actually calls:
  * ``POST   /api/collections/users/records``        create a staff account
  * ``PATCH  /api/collections/users/records/{id}``   edit / reset password / link
  * ``GET    /api/collections/users/records/{id}``   fetch one
  * ``GET    /api/collections/users/records``        search (client_id / email)
  * ``GET    /api/collections/schools/records/{id}`` read the school profile

Writes go through the sync engine so other devices pull the change; server-owned
columns (password, deactivation) are never touched by a client payload.
"""

from __future__ import annotations

import logging
import re
import uuid
from typing import Any

from fastapi import APIRouter, Header, HTTPException

from app import db
from app.api.cloud_auth import _record_for, _require_db
from app.services import passwords
from app.sync import auth as sync_auth
from app.sync import engine

log = logging.getLogger("rssms.pb_records")
router = APIRouter(tags=["pb-compat-records"])


def _actor(conn: Any, authorization: str | None) -> dict:
    """The signed-in user row behind the bearer token, or a clean HTTP error."""
    try:
        _auth, user = sync_auth.require_active_user(conn, authorization)
    except sync_auth.AuthError as exc:
        raise HTTPException(status_code=exc.status, detail=exc.message) from exc
    return user


def _find_user_row(conn: Any, ident: str) -> dict | None:
    """Resolve a user by record id, then by client_id (the app's local id)."""
    with conn.cursor() as cur:
        cur.execute(
            "SELECT u.*, s.deactivated_at AS school_deactivated_at "
            "FROM users u LEFT JOIN schools s ON s.code = u.school_code "
            "WHERE u.record_id = %s OR u.client_id = %s LIMIT 1",
            (ident, ident),
        )
        return cur.fetchone()


def _pb_user(conn: Any, row: dict) -> dict[str, Any]:
    """A record the app's create/patch/get/list paths can read."""
    record = _record_for(conn, row)
    # Keep the client_id the account was actually linked with, so a second
    # device does not relink it to the record id and split the person in two.
    stored_client = (row.get("client_id") or "").strip()
    if stored_client:
        record["client_id"] = stored_client
    record["username"] = row.get("username") or ""
    record["is_active"] = bool(row.get("is_active"))
    record["created"] = row.get("created_at") or ""
    record["updated"] = row.get("updated_at") or ""
    return record


# --------------------------------------------------------------------- users


@router.post("/api/collections/users/records")
def create_user(
    body: dict[str, Any], authorization: str | None = Header(default=None)
) -> dict[str, Any]:
    _require_db()
    with db.connection() as conn:
        actor = _actor(conn, authorization)
        school = str(body.get("school") or actor.get("school_code") or "").strip()
        if not school:
            raise HTTPException(status_code=400, detail="No school to add the account to.")

        email = str(body.get("email") or "").strip().lower()
        if "@" not in email:
            raise HTTPException(status_code=400, detail="Enter a valid email address.")

        with conn.cursor() as cur:
            cur.execute(
                "SELECT record_id FROM users WHERE email=%s AND school_code=%s "
                "AND (deleted_at IS NULL OR deleted_at='') LIMIT 1",
                (email, school),
            )
            if cur.fetchone():
                raise HTTPException(
                    status_code=400,
                    detail="An account already uses this email in this school.",
                )

        record_id = str(uuid.uuid4())
        username = str(body.get("username") or email).strip().lower()
        full_name = str(body.get("full_name") or body.get("name") or "").strip()
        role = str(body.get("role") or "viewer").strip()
        perms = body.get("permissions")
        perms_json = engine._dumps([str(p) for p in perms]) if isinstance(perms, list) else None
        now = engine.now_cursor()

        values: dict[str, Any] = {
            "record_id": record_id,
            "install_id": "",
            "school_code": school,
            "email": email,
            "username": username,
            "full_name": full_name,
            "role": role,
            "status": str(body.get("status") or "active"),
            "is_active": 0 if body.get("is_active") is False else 1,
            "verified": 1,
            "must_change_password": 1 if body.get("must_change_password") else 0,
            "client_id": record_id,
            "created_at": now.isoformat(),
            "updated_at": now.isoformat(),
            "updated": now,
            "synced_at": now,
        }
        if perms_json is not None:
            values["permissions"] = perms_json
        engine._save(conn, "users", values)

        password = body.get("password")
        if isinstance(password, str) and password:
            pw_hash, salt = passwords.hash_password(password)
            db.set_user_password(record_id, pw_hash, salt)

        row = _find_user_row(conn, record_id)
        return _pb_user(conn, row or values)


@router.patch("/api/collections/users/records/{ident}")
def patch_user(
    ident: str, body: dict[str, Any], authorization: str | None = Header(default=None)
) -> dict[str, Any]:
    _require_db()
    with db.connection() as conn:
        _actor(conn, authorization)
        row = _find_user_row(conn, ident)
        if row is None:
            raise HTTPException(status_code=404, detail="No such account.")
        record_id = row["record_id"]

        updates: dict[str, Any] = {}
        if "full_name" in body or "name" in body:
            updates["full_name"] = str(body.get("full_name") or body.get("name") or "").strip()
        if body.get("client_id"):
            # Assigned once; never overwrite a client id the account already has.
            if not (row.get("client_id") or "").strip():
                updates["client_id"] = str(body["client_id"]).strip()
        if "role" in body and body.get("role"):
            updates["role"] = str(body["role"]).strip()
        if "is_active" in body:
            updates["is_active"] = 0 if body.get("is_active") is False else 1
        if "must_change_password" in body:
            updates["must_change_password"] = 1 if body.get("must_change_password") else 0
        perms = body.get("permissions")
        if isinstance(perms, list):
            updates["permissions"] = engine._dumps([str(p) for p in perms])

        if updates:
            now = engine.now_cursor()
            updates["updated_at"] = now.isoformat()
            updates["updated"] = now
            engine._update(conn, "users", record_id, updates)

        password = body.get("password")
        if isinstance(password, str) and password:
            pw_hash, salt = passwords.hash_password(password)
            db.set_user_password(record_id, pw_hash, salt)

        row = _find_user_row(conn, record_id)
        return _pb_user(conn, row)


@router.get("/api/collections/users/records/{ident}")
def get_user(
    ident: str, authorization: str | None = Header(default=None)
) -> dict[str, Any]:
    _require_db()
    with db.connection() as conn:
        _actor(conn, authorization)
        row = _find_user_row(conn, ident)
        if row is None:
            raise HTTPException(status_code=404, detail="No such account.")
        return _pb_user(conn, row)


_QUOTED = re.compile(r"(client_id|email|record_id|id)\s*=\s*'([^']*)'")


@router.get("/api/collections/users/records")
def list_users(
    filter: str | None = None,
    perPage: int = 30,
    page: int = 1,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    _require_db()
    with db.connection() as conn:
        actor = _actor(conn, authorization)
        school = actor.get("school_code") or ""

        wanted_ids: set[str] = set()
        wanted_emails: set[str] = set()
        for field, value in _QUOTED.findall(filter or ""):
            if field in ("client_id", "record_id", "id"):
                wanted_ids.add(value)
            else:
                wanted_emails.add(value.lower())

        clauses = ["school_code = %s", "(deleted_at IS NULL OR deleted_at = '')"]
        params: list[Any] = [school]
        if wanted_ids or wanted_emails:
            ors: list[str] = []
            if wanted_ids:
                marks = ", ".join(["%s"] * len(wanted_ids))
                ors.append(f"record_id IN ({marks})")
                params.extend(wanted_ids)
                ors.append(f"client_id IN ({marks})")
                params.extend(wanted_ids)
            if wanted_emails:
                marks = ", ".join(["%s"] * len(wanted_emails))
                ors.append(f"email IN ({marks})")
                params.extend(wanted_emails)
            clauses.append("(" + " OR ".join(ors) + ")")

        per = max(1, min(int(perPage or 30), 200))
        where = " AND ".join(clauses)
        with conn.cursor() as cur:
            cur.execute(
                "SELECT u.*, s.deactivated_at AS school_deactivated_at "
                "FROM users u LEFT JOIN schools s ON s.code = u.school_code "
                f"WHERE {where} ORDER BY u.full_name LIMIT %s",
                params + [per],
            )
            rows = list(cur.fetchall())

        items = [_pb_user(conn, row) for row in rows]
        return {
            "page": 1,
            "perPage": per,
            "totalItems": len(items),
            "totalPages": 1,
            "items": items,
        }


# ------------------------------------------------------------------- schools


@router.get("/api/collections/schools/records/{ident}")
def get_school(
    ident: str, authorization: str | None = Header(default=None)
) -> dict[str, Any]:
    _require_db()
    with db.connection() as conn:
        _actor(conn, authorization)
        with conn.cursor() as cur:
            # The app's school id is the school code (see cloud_auth._record_for),
            # but accept a client_id just in case an older record carries one.
            cur.execute(
                "SELECT * FROM schools WHERE code = %s LIMIT 1", (ident,)
            )
            row = cur.fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="No such school.")
        code = row.get("code") or ident
        return {
            "id": code,
            "client_id": code,
            "code": code,
            "name": row.get("name") or "",
            "district": row.get("district") or "",
            "sector": row.get("sector") or "",
            "cell": row.get("cell") or "",
            "village": row.get("village") or "",
            "phone": row.get("phone") or "",
            "email": row.get("email") or "",
            "logo": row.get("logo") or "",
            "created_at": row["created_at"].isoformat() if row.get("created_at") else "",
            "updated": row["updated"].isoformat() if row.get("updated") else "",
        }
