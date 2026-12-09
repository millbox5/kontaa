"""Shared admin-token guard for the web admin API.

Kept in its own neutral module (not in ``licence.py``) so the account and
deactivation endpoints do not depend on the licensing package, which is slated
for removal. Authentication is the operator's ``X-Admin-Token`` header checked
against ``LICENCE_ADMIN_TOKEN``.
"""

from __future__ import annotations

import hmac

from fastapi import Header, HTTPException, Request

from app.settings import settings


def admin_actor(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> str:
    """FastAPI dependency: verify the admin token, return the actor label."""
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
