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

from typing import Any

from fastapi import APIRouter, Depends, HTTPException

from app import db
from app.api._admin import admin_actor

router = APIRouter(tags=["admin-accounts"])


@router.get("/api/v1/admin/schools")
def list_schools(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT code, name, created_at, deactivated_at FROM schools ORDER BY name"
            )
            rows = list(cur.fetchall())
    return {
        "schools": [
            {
                "code": r["code"],
                "name": r.get("name") or r["code"],
                "deactivated": r.get("deactivated_at") is not None,
                "deactivatedAt": r.get("deactivated_at").isoformat() if r.get("deactivated_at") else None,
            }
            for r in rows
        ]
    }


@router.get("/api/v1/admin/users")
def list_users(
    school: str | None = None, _actor: str = Depends(admin_actor)
) -> dict[str, Any]:
    clause = "WHERE u.school_code = %s" if school else ""
    params = (school,) if school else ()
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT u.record_id, u.email, u.username, u.full_name, u.role, "
                "u.school_code, u.status, u.is_active, u.deactivated_at "
                f"FROM users u {clause} ORDER BY u.full_name",
                params,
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
                "status": r.get("status") or "active",
                "deactivated": r.get("deactivated_at") is not None,
            }
            for r in rows
        ]
    }


@router.post("/api/v1/admin/schools/{code}/deactivate")
def deactivate_school(code: str, _actor: str = Depends(admin_actor)) -> dict[str, Any]:
    if not db.set_school_deactivated(code, True):
        raise HTTPException(status_code=404, detail="That school was not found.")
    return {"ok": True, "school": code, "deactivated": True}


@router.post("/api/v1/admin/schools/{code}/activate")
def activate_school(code: str, _actor: str = Depends(admin_actor)) -> dict[str, Any]:
    if not db.set_school_deactivated(code, False):
        raise HTTPException(status_code=404, detail="That school was not found.")
    return {"ok": True, "school": code, "deactivated": False}


@router.post("/api/v1/admin/users/{record_id}/deactivate")
def deactivate_user(record_id: str, _actor: str = Depends(admin_actor)) -> dict[str, Any]:
    if not db.set_user_deactivated(record_id, True):
        raise HTTPException(status_code=404, detail="That account was not found.")
    return {"ok": True, "user": record_id, "deactivated": True}


@router.post("/api/v1/admin/users/{record_id}/activate")
def activate_user(record_id: str, _actor: str = Depends(admin_actor)) -> dict[str, Any]:
    if not db.set_user_deactivated(record_id, False):
        raise HTTPException(status_code=404, detail="That account was not found.")
    return {"ok": True, "user": record_id, "deactivated": False}
