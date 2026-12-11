"""Admin endpoints for publishing the Android app to Google Play.

The panel calls these with the same X-Admin-Token it uses for licences and
releases. This server dispatches the GitHub workflow with the repository and
token it already holds, so the panel needs no GitHub credentials. It also
relays Play credentials into the repository's Actions secrets, encrypted and
write-only — see app/play_credentials.py.
"""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Header, HTTPException, Query
from fastapi.responses import RedirectResponse
from pydantic import BaseModel

from app import play_admin, play_credentials
from app.api.licence import _admin

router = APIRouter(tags=["play"])


class PlayCredentials(BaseModel):
    """One write-only field per managed secret; empty fields are left alone."""

    service_account_json: str | None = None
    keystore_base64: str | None = None
    keystore_password: str | None = None
    key_alias: str | None = None
    key_password: str | None = None


def _failure(exc: play_admin.PlayError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


@router.get("/api/v1/admin/play")
def admin_play_status(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return play_admin.status()


@router.post("/api/v1/admin/play/publish")
async def admin_play_publish(
    body: play_admin.PlayListing,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, str]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return await play_admin.dispatch_publish(body)
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc


@router.get("/api/v1/admin/play/credentials")
async def admin_play_credentials_status(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Which Play secrets exist, and when each was last replaced. Never values."""
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return await play_credentials.credentials_status()
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc


@router.put("/api/v1/admin/play/credentials")
async def admin_play_credentials_save(
    body: PlayCredentials,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Encrypts what was sent and stores it as GitHub Actions secrets.

    GitHub secrets are write-only: after this call neither this server nor
    GitHub can show the value again, only replace it. Nothing is kept here.
    """
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return await play_credentials.save_credentials(body.model_dump())
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc


@router.post("/api/v1/admin/play/oauth/start")
def admin_play_oauth_start(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, str]:
    """Starts the browser-based Google Play account consent flow."""
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return {"url": play_admin.oauth_start_url()}
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc


@router.get("/api/v1/admin/play/oauth/callback")
async def admin_play_oauth_callback(
    code: str | None = None,
    state: str = "",
    error: str | None = None,
) -> RedirectResponse:
    """Completes Google consent and stores the refresh token as a GitHub secret."""
    try:
        if not play_admin.verify_oauth_state(state):
            raise play_admin.PlayError("The Google Play authorization expired or could not be verified.", 400)
        if error or not code:
            result = "denied"
        else:
            await play_admin.finish_oauth(code, state)
            result = "connected"
    except play_admin.PlayError:
        result = "failed"
    try:
        return RedirectResponse(play_admin.oauth_result_url(result), status_code=303)
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc


@router.get("/api/v1/admin/play/runs")
async def admin_play_runs(
    limit: int = Query(default=10, ge=1, le=30),
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return await play_admin.list_runs(limit)
    except play_admin.PlayError as exc:
        raise _failure(exc) from exc
