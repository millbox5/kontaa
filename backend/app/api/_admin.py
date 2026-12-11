"""Shared Admin-session guard for the web Admin API.

Kept in its own neutral module (not in ``licence.py``) so the account and
deactivation endpoints do not depend on the licensing package. New panel
requests use MySQL-backed Admin sessions; the legacy token remains available
for existing automation that has not migrated.
"""

from __future__ import annotations

import hmac

from fastapi import Header, HTTPException, Request

from app.settings import settings


def admin_actor(
    authorization: str | None = Header(default=None),
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> str:
    """FastAPI dependency: verify the Admin session or legacy automation token."""
    if isinstance(authorization, str) and authorization.strip():
        from app.api.admin_auth import require_admin

        principal = require_admin(authorization)
        return principal.email

    expected = settings.licence_admin_token
    if not expected:
        raise HTTPException(
            status_code=503,
            detail="The admin API is disabled (LICENCE_ADMIN_TOKEN is empty).",
        )
    if not x_admin_token or not hmac.compare_digest(x_admin_token, expected):
        raise HTTPException(status_code=401, detail="Invalid admin token.")
    return (x_admin_actor or "admin").strip()[:191] or "admin"


def client_ip(request: Request) -> str:
    forwarded = request.headers.get("x-forwarded-for", "")
    if forwarded:
        return forwarded.split(",", 1)[0].strip()
    return request.client.host if request.client else ""
