"""Device seats — the Python twin of pb_hooks/sessions.pb.js + sessions.js.

One ``user_sessions`` row per signed-in device. Signing in on one device never
ends another's; only a repeat sign-in on the *same* install replaces that
install's earlier seat. Administrators can list and revoke seats across their
school.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from typing import Any

from fastapi import APIRouter, HTTPException, Request

from app import db
from app.sync import auth as sync_auth
from app.sync import engine

router = APIRouter(tags=["sessions"])


def _auth(conn: Any, request: Request) -> dict:
    try:
        auth, _user = sync_auth.require_active_user(conn, request.headers.get("authorization"))
        return auth
    except sync_auth.AuthError as exc:
        raise HTTPException(status_code=exc.status, detail=exc.message) from exc


def _is_live(seat: dict, now: datetime) -> bool:
    if seat.get("revoked_at"):
        return False
    last = sync_auth._seconds_since(seat.get("last_seen_at") or "")
    return last < sync_auth.LIVE_MINUTES * 60


@router.post("/api/v1/session/start")
async def session_start(request: Request) -> dict[str, Any]:
    body = await request.json()
    body = body if isinstance(body, dict) else {}
    with db.connection() as conn:
        auth = _auth(conn, request)
        install = engine.text(body.get("installId"), 64)
        if not install:
            raise HTTPException(status_code=400, detail="The device did not say who it is.")
        label = engine.text(body.get("deviceLabel"), 96) or "another computer"
        now = engine.now_text()

        # Replace only this install's own earlier seat.
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id FROM user_sessions WHERE user_id = %s AND install_id = %s "
                "AND (revoked_at IS NULL OR revoked_at = '')",
                (auth["id"], install),
            )
            for row in cur.fetchall():
                engine._update(
                    conn,
                    "user_sessions",
                    row["id"],
                    {"revoked_at": now, "revoked_reason": "Signed in again on this computer"},
                )

        session_id = str(uuid.uuid4())
        engine._save(
            conn,
            "user_sessions",
            {
                "id": session_id,
                "user_id": auth["id"],
                "school_code": auth["school"],
                "install_id": install,
                "device_label": label,
                "app_version": engine.text(body.get("appVersion"), 32),
                "started_at": now,
                "last_seen_at": now,
                "created_at": engine.now_cursor(),
            },
        )
    return {"sessionId": session_id, "liveMinutes": sync_auth.LIVE_MINUTES}


@router.post("/api/v1/session/end")
async def session_end(request: Request) -> dict[str, bool]:
    sid = engine.text(request.headers.get("x-kontaa-session"), 64)
    if sid:
        with db.connection() as conn:
            try:
                auth = _auth(conn, request)
            except HTTPException:
                return {"ok": True}
            seat = engine._get(conn, "user_sessions", sid)
            if seat and seat.get("user_id") == auth["id"] and not seat.get("revoked_at"):
                engine._update(
                    conn,
                    "user_sessions",
                    sid,
                    {"revoked_at": engine.now_text(), "revoked_reason": "Signed out"},
                )
    return {"ok": True}


@router.post("/api/v1/session/presence")
def session_presence(request: Request) -> dict[str, bool]:
    with db.connection() as conn:
        auth = _auth(conn, request)
        sid = engine.text(request.headers.get("x-kontaa-session"), 64)
        if not sid:
            raise HTTPException(status_code=400, detail="This device session is missing.")
        try:
            sync_auth.seat_check(conn, auth, sid)
        except sync_auth.AuthError as exc:
            raise HTTPException(status_code=exc.status, detail=exc.message) from exc
        engine._update(conn, "user_sessions", sid, {"presence_at": engine.now_text()})
    return {"ok": True}


@router.get("/api/v1/sessions")
def sessions_list(request: Request) -> dict[str, Any]:
    with db.connection() as conn:
        auth = _auth(conn, request)
        if not engine.has_permission(auth, "users.sessions"):
            raise HTTPException(status_code=403, detail="You cannot see where people are signed in.")
        now = datetime.now(timezone.utc)
        with conn.cursor() as cur:
            cur.execute(
                "SELECT us.*, u.full_name, u.email FROM user_sessions us "
                "LEFT JOIN users u ON u.record_id = us.user_id "
                "WHERE us.school_code = %s AND (us.revoked_at IS NULL OR us.revoked_at = '') "
                "ORDER BY us.last_seen_at DESC LIMIT 500",
                (auth["school"],),
            )
            rows = list(cur.fetchall())
        out = [
            {
                "id": r["id"],
                "userName": r.get("full_name") or "",
                "email": r.get("email") or "",
                "device": r.get("device_label") or "",
                "appVersion": r.get("app_version") or "",
                "startedAt": r.get("started_at") or "",
                "lastSeenAt": r.get("last_seen_at") or "",
                "live": _is_live(r, now),
                "active": sync_auth._seconds_since(r.get("presence_at") or "")
                < sync_auth.PRESENCE_SECONDS,
            }
            for r in rows
        ]
    return {"sessions": out}


@router.post("/api/v1/sessions/{session_id}/revoke")
def session_revoke(session_id: str, request: Request) -> dict[str, bool]:
    with db.connection() as conn:
        auth = _auth(conn, request)
        if not engine.has_permission(auth, "users.sessions"):
            raise HTTPException(status_code=403, detail="You cannot sign other people out.")
        seat = engine._get(conn, "user_sessions", engine.text(session_id, 64))
        if not seat or seat.get("school_code") != auth["school"]:
            raise HTTPException(status_code=404, detail="That session was not found.")
        engine._update(
            conn,
            "user_sessions",
            seat["id"],
            {"revoked_at": engine.now_text(), "revoked_reason": "Signed out by an administrator"},
        )
    return {"ok": True}
