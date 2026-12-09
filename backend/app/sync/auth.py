"""Turn a bearer token into the signed-in account the engine works with.

This is the Python twin of ``sync.js``'s ``requireActiveUser`` plus
``sessions.js``'s seat check. A sync (or account) request carries:

* ``Authorization: Bearer <token>`` — the sign-in session, stored in
  ``auth_sessions`` (durable, so a restart does not sign everyone out).
* ``X-Kontaa-Session: <id>`` — this device's seat, stored in ``user_sessions``.
  Optional: a build that never sends it keeps working; when sent, a seat that
  an administrator (or a re-sign-in) ended stops the request with 401.
"""

from __future__ import annotations

from datetime import timedelta
from typing import Any

from app import db
from app.sync import approvals as ap
from app.sync import engine

SESSION_TTL = timedelta(days=30)
TOUCH_SECONDS = 60
LIVE_MINUTES = 30
PRESENCE_SECONDS = 45
ENDED_PREFIX = "SESSION_ENDED: "


class AuthError(Exception):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.message = message


def token_from_header(authorization: str | None) -> str:
    if not authorization:
        return ""
    parts = authorization.split()
    if len(parts) == 2 and parts[0].lower() == "bearer":
        return parts[1]
    return authorization.strip()


def _load_user(conn: Any, record_id: str) -> dict | None:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT u.record_id, u.email, u.username, u.full_name, u.role, "
            "u.school_code, u.status, u.is_active, u.permissions, "
            "u.must_change_password, u.deactivated_at, "
            "s.deactivated_at AS school_deactivated_at, s.name AS school_name "
            "FROM users u LEFT JOIN schools s ON s.code = u.school_code "
            "WHERE u.record_id = %s LIMIT 1",
            (record_id,),
        )
        return cur.fetchone()


def build_auth(conn: Any, user: dict) -> dict:
    """The dict the engine expects: id, school, role, permissions, status."""
    perms = ap.parse_list(user.get("permissions"))
    if not perms:
        perms = engine.role_permissions(
            conn, user.get("role") or "", user.get("school_code") or ""
        )
    return {
        "id": user["record_id"],
        "school": user.get("school_code") or "",
        "role": user.get("role") or "",
        "permissions": [str(p) for p in perms],
        "status": user.get("status") or "active",
    }


def deactivation_scope(user: dict) -> str | None:
    """``"school"`` or ``"account"`` when access is blocked, else None.

    The app keys its lock screen on this: a paused school locks every account
    on the computer, a deactivated account only that person.
    """
    if user.get("school_deactivated_at") is not None:
        return "school"
    if user.get("deactivated_at") is not None:
        return "account"
    return None


def deactivation_reason(user: dict) -> str | None:
    """A human message when the account is blocked, else None."""
    if user.get("school_deactivated_at") is not None:
        return (
            "Your school's access has been paused. Please contact your "
            "supplier to restore it."
        )
    if user.get("deactivated_at") is not None:
        return (
            "Your account has been deactivated. Please contact your school "
            "administrator."
        )
    return None


def require_active_user(conn: Any, authorization: str | None) -> tuple[dict, dict]:
    """Resolve the bearer token to ``(auth, user_row)`` or raise AuthError.

    Mirrors ``requireActiveUser``: the account must exist, be ``active`` and be
    linked to a school. A deactivated account (its own, or its school's) is
    refused here too — belt and braces with the app's full-screen gate.
    """
    token = token_from_header(authorization)
    if not token:
        raise AuthError(401, "Sign in with a school account to sync.")
    session = db.find_auth_session(token)
    if session is None:
        raise AuthError(401, "Your session has expired. Sign in again.")
    user = _load_user(conn, session["user_id"])
    if user is None:
        raise AuthError(401, "This account is no longer available.")
    if (user.get("status") or "active") != "active" or not user.get("is_active"):
        raise AuthError(403, "This account is not active.")
    if not user.get("school_code"):
        raise AuthError(403, "This account is not linked to a school.")
    blocked = deactivation_reason(user)
    if blocked:
        raise AuthError(403, blocked)
    # Extend the sliding session window on every authenticated call.
    db.touch_auth_session(token, db.now_utc() + SESSION_TTL)
    return build_auth(conn, user), user


# --------------------------------------------------------------------------- #
# Seat sessions (X-Kontaa-Session)
# --------------------------------------------------------------------------- #


def seat_check(conn: Any, auth: dict, session_id: str) -> None:
    """Raise AuthError(401) when a named seat has ended. No header → no-op."""
    sid = engine.text(session_id, 64)
    if not sid:
        return
    seat = engine._get(conn, "user_sessions", sid)
    if not seat or seat.get("user_id") != auth["id"]:
        raise AuthError(
            401, ENDED_PREFIX + "This session is not recognised. Sign in again."
        )
    if seat.get("revoked_at"):
        reason = seat.get("revoked_reason") or "This session was ended."
        raise AuthError(401, ENDED_PREFIX + reason + " Sign in again to continue syncing.")
    # Touch at most once a minute.
    last = seat.get("last_seen_at") or ""
    now = engine.now_text()
    if _seconds_since(last) > TOUCH_SECONDS:
        engine._update(conn, "user_sessions", sid, {"last_seen_at": now})


def _seconds_since(value: str) -> float:
    from datetime import datetime, timezone

    raw = (value or "").strip().replace(" ", "T")
    if not raw:
        return 1e9
    try:
        parsed = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        return 1e9
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return (datetime.now(timezone.utc) - parsed).total_seconds()
