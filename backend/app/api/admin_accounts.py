"""Web-admin deactivate/activate — the replacement for the licence kill switch.

An operator can pause a whole school or a single account, each at their own
choice. The block is server-authoritative: ``require_active_user`` refuses sync
for a paused account (or one whose school is paused), and the app shows a
full-screen "deactivated" message until the operator flips it back.

The flags live on the server-owned columns ``schools.deactivated_at`` and
``users.deactivated_at``; the sync path never writes them, so a client pushing
an old copy of the account cannot undo a pause.
"""

from __future__ import annotations

import json
import logging
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query

from app import db
from app.api._admin import admin_actor
from app.sync import auth as sync_auth

router = APIRouter(tags=["admin-accounts"])
log = logging.getLogger("kontaa.admin.accounts")


def _iso(value: Any) -> str | None:
    if isinstance(value, datetime):
        return value.isoformat() + ("" if value.tzinfo else "Z")
    return None


@router.get("/api/v1/admin/schools")
def list_schools(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT s.code, s.name, s.created_at, s.deactivated_at, "
                "COUNT(u.record_id) AS users, "
                "SUM(CASE WHEN u.deactivated_at IS NULL AND u.status = 'active' "
                "AND u.is_active = 1 THEN 1 ELSE 0 END) AS active_users, "
                "MAX(u.last_login_at) AS last_login_at "
                "FROM schools s LEFT JOIN users u ON u.school_code = s.code "
                "GROUP BY s.code, s.name, s.created_at, s.deactivated_at ORDER BY s.name"
            )
            rows = list(cur.fetchall())
            cur.execute(
                "SELECT record_id, payload FROM sync_records "
                "WHERE entity='schools' AND payload IS NOT NULL"
            )
            profiles: dict[str, dict[str, Any]] = {}
            for record in cur.fetchall():
                payload = record["payload"]
                profile = json.loads(payload) if isinstance(payload, str) else payload
                if not isinstance(profile, dict):
                    raise HTTPException(status_code=500, detail="A school profile is malformed.")
                for key in (record["record_id"], str(profile.get("code") or "")):
                    if key:
                        profiles[key] = profile
    return {
        "schools": [
            {
                **profiles.get(r["code"], {}),
                "id": r["code"],
                "code": r["code"],
                "name": r.get("name") or r["code"],
                "profile": profiles.get(r["code"], {}),
                "createdAt": _iso(r.get("created_at")),
                "deactivated": r.get("deactivated_at") is not None,
                "deactivatedAt": _iso(r.get("deactivated_at")),
                "users": int(r.get("users") or 0),
                "activeUsers": int(r.get("active_users") or 0),
                "lastLoginAt": _iso(r.get("last_login_at")),
            }
            for r in rows
        ]
    }


@router.get("/api/v1/admin/users")
def list_users(
    school: str | None = None,
    q: str = Query(default="", max_length=120),
    limit: int = Query(default=500, ge=1, le=2000),
    _actor: str = Depends(admin_actor),
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if school:
        clauses.append("u.school_code = %s")
        params.append(school)
    if q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(u.full_name LIKE %s OR u.email LIKE %s OR u.username LIKE %s)")
        params.extend([like, like, like])
    where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT u.record_id, u.email, u.username, u.full_name, u.role, "
                "u.school_code, u.status, u.is_active, u.deactivated_at, u.last_login_at, "
                "s.name AS school_name, s.deactivated_at AS school_deactivated_at "
                f"FROM users u LEFT JOIN schools s ON s.code = u.school_code {where} "
                "ORDER BY s.name, u.full_name LIMIT %s",
                (*params, limit),
            )
            rows = list(cur.fetchall())
    return {
        "users": [
            {
                "id": r["record_id"],
                "email": r.get("email") or "",
                "username": r.get("username") or "",
                "fullName": r.get("full_name") or "",
                "role": r.get("role") or "",
                "school": r.get("school_code") or "",
                "schoolName": r.get("school_name") or r.get("school_code") or "",
                "status": r.get("status") or "active",
                "isActive": bool(r.get("is_active")),
                "deactivated": r.get("deactivated_at") is not None,
                "deactivatedAt": _iso(r.get("deactivated_at")),
                "schoolDeactivated": r.get("school_deactivated_at") is not None,
                "lastLoginAt": _iso(r.get("last_login_at")),
            }
            for r in rows
        ]
    }


@router.get("/api/v1/admin/office")
def admin_office(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    if not db.enabled():
        raise HTTPException(status_code=503, detail="Cloud accounts are not available.")
    now = datetime.now().astimezone()
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT d.id, d.school_code, d.install_id, d.machine_id, d.device_label, "
                "d.app_version, d.last_seen_at, d.last_pull_at, s.name AS school_name "
                "FROM sync_devices d LEFT JOIN schools s ON s.code=d.school_code "
                "ORDER BY d.last_seen_at DESC LIMIT 1000"
            )
            device_rows = list(cur.fetchall())
            cur.execute(
                "SELECT us.id, us.school_code, us.user_id, us.install_id, us.device_label, us.app_version, "
                "us.started_at, us.last_seen_at, us.presence_at, us.revoked_at, "
                "u.full_name, u.email, u.role, u.status, u.is_active, u.deactivated_at, "
                "s.name AS school_name "
                "FROM user_sessions us "
                "LEFT JOIN users u ON u.record_id=us.user_id "
                "LEFT JOIN schools s ON s.code=us.school_code "
                "ORDER BY us.last_seen_at DESC LIMIT 1000"
            )
            session_rows = list(cur.fetchall())
    return {
        "devices": [
            {
                "id": row["id"],
                "schoolCode": row.get("school_code") or "",
                "schoolName": row.get("school_name") or row.get("school_code") or "",
                "installId": row.get("install_id") or "",
                "machineId": row.get("machine_id") or "",
                "label": row.get("device_label") or "",
                "appVersion": row.get("app_version") or "",
                "lastSeenAt": row.get("last_seen_at") or "",
                "lastPullAt": row.get("last_pull_at") or "",
            }
            for row in device_rows
        ],
        "sessions": [
            {
                "id": row["id"],
                "schoolCode": row.get("school_code") or "",
                "schoolName": row.get("school_name") or row.get("school_code") or "",
                "userId": row.get("user_id") or "",
                "installId": row.get("install_id") or "",
                "userName": row.get("full_name") or "",
                "email": row.get("email") or "",
                "role": row.get("role") or "",
                "status": row.get("status") or "active",
                "isActive": bool(row.get("is_active")),
                "deactivated": row.get("deactivated_at") is not None,
                "device": row.get("device_label") or "",
                "appVersion": row.get("app_version") or "",
                "startedAt": row.get("started_at") or "",
                "lastSeenAt": row.get("last_seen_at") or "",
                "live": not row.get("revoked_at")
                and sync_auth._seconds_since(row.get("last_seen_at") or "")
                < sync_auth.LIVE_MINUTES * 60,
                "active": not row.get("revoked_at")
                and sync_auth._seconds_since(row.get("presence_at") or "")
                < sync_auth.PRESENCE_SECONDS,
            }
            for row in session_rows
        ],
        "generatedAt": now.isoformat(),
    }


def _switch(kind: str, target: str, deactivated: bool, actor: str) -> dict[str, Any]:
    found = (
        db.set_school_deactivated(target, deactivated)
        if kind == "school"
        else db.set_user_deactivated(target, deactivated)
    )
    if not found:
        raise HTTPException(
            status_code=404,
            detail="That school was not found." if kind == "school" else "That account was not found.",
        )
    log.info("%s %s %s by %s", kind, target, "deactivated" if deactivated else "activated", actor or "?")
    return {"ok": True, kind if kind == "school" else "user": target, "deactivated": deactivated}


@router.post("/api/v1/admin/schools/{code}/deactivate")
def deactivate_school(code: str, actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _switch("school", code, True, actor)


@router.post("/api/v1/admin/schools/{code}/activate")
def activate_school(code: str, actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _switch("school", code, False, actor)


@router.post("/api/v1/admin/users/{record_id}/deactivate")
def deactivate_user(record_id: str, actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _switch("user", record_id, True, actor)


@router.post("/api/v1/admin/users/{record_id}/activate")
def activate_user(record_id: str, actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _switch("user", record_id, False, actor)


@router.get("/api/v1/app/access")
def app_access(school: str = Query(default="", max_length=64)) -> dict[str, Any]:
    """Whether a school is paused, for a locked app that holds no live sign-in.

    The lock screen asks this so a resumed school unlocks on "Check again"
    even when the computer's session has expired. It reveals nothing but the
    pause flag of a code the caller already knows.
    """
    return {"school": school.strip(), "paused": db.school_deactivated(school)}
