from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Header, HTTPException
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, Field

from app import google_drive
from app.api.licence import _admin

router = APIRouter(tags=["google-drive-backups"])
log = logging.getLogger("google_drive.api")


class BackupAction(BaseModel):
    action: str
    backupId: str = ""
    confirmName: str = ""
    enabled: bool | None = None
    retentionDays: int = Field(default=30, ge=1, le=365)


@router.get("/api/v1/admin/google-drive")
def google_drive_status(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return google_drive.status()


@router.get("/api/v1/admin/google-drive/backups")
def google_drive_backups(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    state = google_drive.status()
    files = []
    if state["connected"]:
        try:
            files = google_drive.list_backups()
        except google_drive.DriveError as exc:
            state["driveError"] = exc.message
    return {"status": state, "backups": files}


@router.post("/api/v1/admin/google-drive/oauth/start")
def google_drive_oauth_start(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, str]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    log.info("Google Drive OAuth started by %s", actor)
    try:
        return google_drive.start_oauth()
    except google_drive.DriveError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc


@router.get("/api/v1/admin/google-drive/oauth/callback")
def google_drive_oauth_callback(
    code: str | None = None,
    state: str = "",
    error: str | None = None,
) -> RedirectResponse:
    result = "connected"
    try:
        google_drive.finish_oauth(code=code, state=state, error=error)
    except google_drive.DriveError as exc:
        log.warning("Google Drive OAuth callback failed: %s", exc.message)
        result = "error"
    try:
        return RedirectResponse(google_drive.callback_url(result), status_code=303)
    except google_drive.DriveError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc


@router.post("/api/v1/admin/google-drive/backups")
def google_drive_backup_action(
    body: BackupAction,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        if body.action == "auto":
            if body.enabled is None:
                raise google_drive.DriveError("Choose whether automatic backups should be enabled.")
            result = google_drive.set_auto_backup(body.enabled, body.retentionDays)
            log.info("Google Drive automatic backup %s by %s", "enabled" if body.enabled else "disabled", actor)
            return {"status": result}
        if body.action == "backup":
            job = google_drive.start_job("backup")
            log.info("Google Drive full-system backup started by %s", actor)
            return {"job": job}
        if body.action == "restore":
            if not body.backupId or not body.confirmName:
                raise google_drive.DriveError("Select a backup and confirm its exact filename.")
            job = google_drive.start_job(
                "restore",
                file_id=body.backupId,
                expected_name=body.confirmName,
            )
            log.warning("Google Drive full-system restore started by %s for %s", actor, body.confirmName)
            return {"job": job}
        raise google_drive.DriveError("Choose auto, backup or restore.")
    except google_drive.DriveError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc


@router.delete("/api/v1/admin/google-drive")
def google_drive_disconnect(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, bool]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        google_drive.disconnect()
        log.warning("Google Drive disconnected by %s", actor)
        return {"ok": True}
    except google_drive.DriveError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc
