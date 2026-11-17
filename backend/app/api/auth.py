"""Cloud sign-in with an emailed one-time passcode.

The desktop app asks for a code for an email address, the user types it back,
and the server answers with a session token plus the account's role. After that
first online sign-in the app works entirely offline: the local database keeps
the account, and the token is only used when the device can reach the server
(to sync, and to re-check the licence).
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, Header, HTTPException
from pydantic import BaseModel, Field

from ..services import email_sender
from ..services.otp_store import store
from ..settings import settings

router = APIRouter(tags=["auth"])


class OtpRequestBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    installId: str = ""
    deviceName: str = ""


class OtpRequestResponse(BaseModel):
    sent: bool
    delivery: str
    expiresInSeconds: int
    message: str = ""
    # Only filled while the server has no SMTP relay configured, so a developer
    # can complete the flow from the terminal. Never sent when SMTP works.
    devCode: str | None = None


class OtpVerifyBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=4, max_length=10)
    installId: str = ""
    deviceName: str = ""


class VerificationRequestBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    # `verify_email` for an account holder, `staff_invite` when an
    # administrator is creating the account for someone else, and
    # `password_setup` / `password_reset` before choosing a password.
    purpose: str = "verify_email"
    name: str = ""


class VerificationVerifyBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=4, max_length=10)


class VerificationVerifyResponse(BaseModel):
    verified: bool
    message: str = ""


class AccountProfile(BaseModel):
    email: str
    displayName: str
    role: str
    installId: str = ""


class OtpVerifyResponse(BaseModel):
    accepted: bool
    token: str = ""
    account: AccountProfile | None = None
    message: str = ""


class MeResponse(BaseModel):
    authenticated: bool
    account: AccountProfile | None = None


def _require_email(email: str) -> str:
    address = email.strip().lower()
    if "@" not in address or address.startswith("@") or address.endswith("@"):
        raise HTTPException(status_code=422, detail="Enter a valid email address.")
    return address


def _display_name_for(email: str) -> str:
    """A readable default until the account holder sets their own name."""
    local = email.split("@")[0]
    parts = [part for part in local.replace(".", " ").replace("_", " ").split() if part]
    if not parts:
        return email
    return " ".join(part.capitalize() for part in parts)


@router.post("/api/v1/auth/request-otp", response_model=OtpRequestResponse)
def request_otp(body: OtpRequestBody) -> OtpRequestResponse:
    address = _require_email(body.email)
    return _issue_code(address, purpose="sign_in", signing_in=True)


@router.post(
    "/api/v1/auth/request-verification", response_model=OtpRequestResponse
)
def request_verification(body: VerificationRequestBody) -> OtpRequestResponse:
    """Emails a code that proves the holder can read this address.

    Separate from sign-in codes so the copy can explain what is being verified
    and, for [staff_invite], tell the recipient to read it to the administrator
    creating their account.
    """
    address = _require_email(body.email)
    purpose = (
        body.purpose
        if body.purpose
        in {"verify_email", "staff_invite", "password_setup", "password_reset"}
        else "verify_email"
    )
    return _issue_code(
        address,
        purpose=purpose,
        recipient_name=body.name,
        signing_in=False,
    )


@router.post("/api/v1/auth/verify-email", response_model=VerificationVerifyResponse)
def verify_email(body: VerificationVerifyBody) -> VerificationVerifyResponse:
    address = _require_email(body.email)
    ok, reason = store.verify(address, body.code.strip())
    return VerificationVerifyResponse(verified=ok, message="" if ok else reason)


def _issue_code(
    address: str,
    *,
    purpose: str,
    recipient_name: str = "",
    signing_in: bool,
) -> OtpRequestResponse:
    wait = store.retry_after(address)
    if wait > 0:
        raise HTTPException(
            status_code=429,
            detail=f"Wait {wait} seconds before asking for another code.",
        )

    code = store.issue(address)
    logging.warning("OTP for %s: %s", address, code)
    channel = email_sender.send_otp_code(
        email=address,
        code=code,
        ttl_seconds=settings.otp_ttl_seconds,
        purpose=purpose,
        recipient_name=recipient_name,
    )

    if channel == "email":
        message = (
            "We emailed you a sign-in code."
            if signing_in
            else f"We emailed a code to {address}."
        )
    else:
        message = (
            "Email is not configured on this server; the code is in the "
            "server log."
        )

    # A development code is a convenience for local runs only. A production
    # deployment must never hand a code back over the same HTTP call.
    dev_code = (
        code
        if channel != "email" and settings.environment.lower() != "production"
        else None
    )

    return OtpRequestResponse(
        sent=True,
        delivery=channel,
        expiresInSeconds=settings.otp_ttl_seconds,
        message=message,
        devCode=dev_code,
    )


@router.post("/api/v1/auth/verify-otp", response_model=OtpVerifyResponse)
def verify_otp(body: OtpVerifyBody) -> OtpVerifyResponse:
    address = _require_email(body.email)
    ok, reason = store.verify(address, body.code.strip())
    if not ok:
        return OtpVerifyResponse(accepted=False, message=reason)

    role = store.role_for_new_account(body.installId)
    session = store.start_session(
        email=address,
        display_name=_display_name_for(address),
        role=role,
        install_id=body.installId,
    )

    return OtpVerifyResponse(
        accepted=True,
        token=session.token,
        account=AccountProfile(
            email=session.email,
            displayName=session.display_name,
            role=session.role,
            installId=session.install_id,
        ),
        message="Signed in.",
    )


@router.get("/api/v1/auth/me", response_model=MeResponse)
def me(authorization: str | None = Header(default=None)) -> MeResponse:
    token = _token_from_header(authorization)
    session = store.session_for(token) if token else None
    if session is None:
        return MeResponse(authenticated=False)
    return MeResponse(
        authenticated=True,
        account=AccountProfile(
            email=session.email,
            displayName=session.display_name,
            role=session.role,
            installId=session.install_id,
        ),
    )


@router.post("/api/v1/auth/sign-out")
def sign_out(authorization: str | None = Header(default=None)) -> dict[str, bool]:
    token = _token_from_header(authorization)
    if token:
        store.end_session(token)
    return {"signedOut": True}


def _token_from_header(authorization: str | None) -> str:
    if not authorization:
        return ""
    parts = authorization.split()
    if len(parts) == 2 and parts[0].lower() == "bearer":
        return parts[1]
    return authorization.strip()
