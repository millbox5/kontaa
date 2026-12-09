"""Operator-editable server settings, driven from the web admin panel.

Today this covers the SMTP account used to email sign-in / password codes, so
a school can be switched from the log-only fallback to real email without a
redeploy. Values are stored in ``app_settings`` and overlay the environment
(see ``app.services.runtime_config``). The password is write-only: it is never
returned, only reported as set or not.
"""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends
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
