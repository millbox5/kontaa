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

import logging
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query

from app import db
from app.api._admin import admin_actor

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
    return {
        "schools": [
            {
                "code": r["code"],
                "name": r.get("name") or r["code"],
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
