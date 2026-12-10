"""Operator-editable server settings, driven from the web admin panel.

Today this covers the SMTP account used to email sign-in / password codes, so
a school can be switched from the log-only fallback to real email without a
redeploy. Values are stored in ``app_settings`` and overlay the environment
(see ``app.services.runtime_config``). The password is write-only: it is never
returned, only reported as set or not.
"""

from __future__ import annotations

import hmac
import secrets
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Path
from pydantic import BaseModel

from app.api._admin import admin_actor
from app.services import email_sender, runtime_config

router = APIRouter(tags=["admin-settings"])


class SmtpSettingsBody(BaseModel):
    host: str = ""
    port: int = 587
    username: str = ""
    # None = leave the stored password unchanged; "" = clear it.
    password: str | None = None
    sender: str = ""
    starttls: bool = True
    timeoutSeconds: int = 15


class SmtpTestBody(BaseModel):
    to: str


class AndroidRolloutBody(BaseModel):
    enabled: bool
    rotateLink: bool = False


def _current() -> dict[str, Any]:
    smtp = runtime_config.effective_smtp()
    return {
        "host": smtp.host,
        "port": smtp.port,
        "username": smtp.username,
        "passwordSet": bool(smtp.password),
        "sender": smtp.sender,
        "starttls": smtp.starttls,
        "timeoutSeconds": smtp.timeout_seconds,
        "configured": smtp.configured,
        "deliveryChannel": email_sender.delivery_channel(),
    }


@router.get("/api/v1/admin/settings/smtp")
def get_smtp(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _current()


@router.put("/api/v1/admin/settings/smtp")
def put_smtp(
    body: SmtpSettingsBody, _actor: str = Depends(admin_actor)
) -> dict[str, Any]:
    values: dict[str, Any] = {
        "smtp_host": body.host.strip(),
        "smtp_port": int(body.port),
        "smtp_username": body.username.strip(),
        "smtp_from": body.sender.strip(),
        "smtp_starttls": "1" if body.starttls else "0",
        "smtp_timeout_seconds": int(body.timeoutSeconds),
    }
    # Only touch the password when one was supplied, so saving the form without
    # re-typing it does not wipe the stored secret.
    if body.password is not None:
        values["smtp_password"] = body.password
    runtime_config.set_many(values)
    return _current()


@router.post("/api/v1/admin/settings/smtp/test")
def test_smtp(
    body: SmtpTestBody, _actor: str = Depends(admin_actor)
) -> dict[str, Any]:
    to = body.to.strip()
    if not to or "@" not in to:
        return {"ok": False, "message": "Enter a valid email address to test."}
    if not runtime_config.effective_smtp().configured:
        return {
            "ok": False,
            "message": "Set the SMTP host and 'from' address first, then save.",
        }
    channel = email_sender.send_otp_code(
        email=to,
        code="123456",
        ttl_seconds=600,
        purpose="verify_email",
        recipient_name="Administrator",
    )
    if channel == "email":
        return {"ok": True, "message": f"A test code was emailed to {to}."}
    return {
        "ok": False,
        "message": "SMTP is set but the message could not be sent. Check the host, port and credentials.",
    }


def _rollout_state() -> dict[str, Any]:
    token = runtime_config.get("android_rollout_token", "") or ""
    enabled = (runtime_config.get("android_rollout_enabled", "0") or "0").strip().lower()
    return {
        "enabled": enabled in {"1", "true", "yes", "on"},
        "shareToken": token or None,
    }


@router.get("/api/v1/admin/settings/android-rollout")
def get_android_rollout(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return _rollout_state()


@router.put("/api/v1/admin/settings/android-rollout")
def put_android_rollout(
    body: AndroidRolloutBody,
    _actor: str = Depends(admin_actor),
) -> dict[str, Any]:
    state = _rollout_state()
    token = state["shareToken"]
    if body.rotateLink or (body.enabled and not token):
        token = secrets.token_urlsafe(32)
    runtime_config.set_many(
        {
            "android_rollout_enabled": "1" if body.enabled else "0",
            "android_rollout_token": token,
        }
    )
    return _rollout_state()


@router.get("/api/v1/app/android-rollout/{token}")
def public_android_rollout(
    token: str = Path(min_length=32, max_length=64, pattern=r"^[A-Za-z0-9_-]+$"),
) -> dict[str, bool]:
    state = _rollout_state()
    stored = state["shareToken"]
    if (
        not state["enabled"]
        or not stored
        or not hmac.compare_digest(token, stored)
    ):
        raise HTTPException(status_code=404, detail="This rollout page is unavailable.")
    return {"enabled": True}
