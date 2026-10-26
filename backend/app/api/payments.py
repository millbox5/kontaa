from __future__ import annotations

import base64
import hmac
import json
from datetime import datetime
from functools import lru_cache
from typing import Any
from urllib.parse import parse_qs

from fastapi import APIRouter, Header, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from app.api.licence import _admin, _ip, _service as _licence_service
from app.licensing.codes import AttemptLimiter
from app.licensing.errors import LicenceFailure
from app.payments.service import PaymentError, PaymentService
from app.settings import settings

router = APIRouter(tags=["payments"])

# Each checkout can push a USSD prompt to someone's phone, so cap how often one
# address can start them.
_checkout_limiter = AttemptLimiter(limit=10, window_seconds=15 * 60)


@lru_cache(maxsize=1)
def _payments() -> PaymentService:
    return PaymentService(licences=_licence_service())


def _fail(exc: PaymentError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


class QuoteBody(BaseModel):
    months: int = 1
    couponCode: str | None = None


class CheckoutBody(BaseModel):
    schoolCode: str
    schoolName: str
    phone: str
    months: int = 1
    couponCode: str | None = None
    refreshToken: str | None = None
    installId: str = ""
    deviceFingerprint: str = ""
    machineId: str = ""
    deviceName: str = ""
    appVersion: str = ""


class StatusBody(BaseModel):
    pollToken: str


class MockApproveBody(BaseModel):
    pollToken: str
    succeed: bool = True


class CouponBody(BaseModel):
    code: str
    percentOff: float = Field(gt=0, le=100)
    maxUses: int | None = None
    validFrom: datetime | None = None
    validUntil: datetime | None = None
    notes: str = ""


class MarkPaidBody(BaseModel):
    reference: str = ""


# ----------------------------------------------------------------- client API


def _missing_payment_settings() -> list[str]:
    """Names (never values) of the settings live payments still need."""
    missing = []
    if (settings.payments_mode or "").lower() != "live":
        missing.append("PAYMENTS_MODE=live")
    for name, value in (
        ("INTOUCH_USERNAME", settings.intouch_username),
        ("INTOUCH_ACCOUNT_NO", settings.intouch_account_no),
        ("INTOUCH_PARTNER_PASSWORD", settings.intouch_partner_password),
        ("PUBLIC_BASE_URL", settings.public_base_url),
    ):
        if not (value or "").strip():
            missing.append(name)
    if settings.public_base_url and not settings.public_base_url.startswith("https://"):
        missing.append("PUBLIC_BASE_URL must start with https://")
    return missing


@router.get("/api/v1/payments/plan")
def payment_plan() -> dict[str, Any]:
    return {
        "plan": settings.plan_code,
        "monthlyPrice": settings.plan_monthly_price_rwf,
        "currency": "RWF",
        "maxMonths": settings.plan_max_months,
        "seats": settings.plan_seats,
        "mode": settings.payments_mode,
        # True only when real mobile money requests will go out.
        "ready": not _missing_payment_settings(),
    }


@router.post("/api/v1/payments/quote")
def payment_quote(body: QuoteBody) -> dict[str, Any]:
    try:
        return _payments().quote(body.months, body.couponCode).to_json()
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.post("/api/v1/payments/checkout")
def payment_checkout(body: CheckoutBody, request: Request) -> dict[str, Any]:
    key = f"checkout:{_ip(request)}"
    try:
        _checkout_limiter.check(key)
    except LicenceFailure as exc:
        raise HTTPException(status_code=429, detail=exc.message) from exc
    _checkout_limiter.fail(key)
    try:
        return _payments().checkout(
            school_code=body.schoolCode,
            school_name=body.schoolName,
            phone=body.phone,
            months=body.months,
            coupon_code=body.couponCode,
            refresh_token=body.refreshToken,
            install_id=body.installId,
            device_fingerprint=body.deviceFingerprint,
            machine_id=body.machineId,
            device_name=body.deviceName,
            app_version=body.appVersion,
        )
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.post("/api/v1/payments/{payment_id}/status")
def payment_status(payment_id: str, body: StatusBody) -> dict[str, Any]:
    try:
        return _payments().status(payment_id, body.pollToken)
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.post("/api/v1/payments/{payment_id}/mock-approve")
def payment_mock_approve(payment_id: str, body: MockApproveBody) -> dict[str, Any]:
    """Test-only stand-in for the phone prompt. Disabled outside mock mode."""
    service = _payments()
    if service.mode != "mock":
        raise HTTPException(status_code=404, detail="Not found")
    try:
        service.status(payment_id, body.pollToken)  # checks the poll token
        return service.mock_approve(payment_id, succeed=body.succeed)
    except PaymentError as exc:
        raise _fail(exc) from exc


def _callback_auth_ok(authorization: str | None) -> bool:
    user = settings.intouch_callback_username
    password = settings.intouch_callback_password
    if not user and not password:
        return True
    if not authorization or not authorization.lower().startswith("basic "):
        return False
    try:
        decoded = base64.b64decode(authorization[6:].strip()).decode("utf-8")
    except Exception:
        return False
    given_user, _, given_password = decoded.partition(":")
    return hmac.compare_digest(given_user, user) and hmac.compare_digest(
        given_password, password
    )


@router.post("/api/v1/payments/intouch/callback/{token}")
async def intouch_callback(
    token: str,
    request: Request,
    authorization: str | None = Header(default=None),
) -> JSONResponse:
    if not _callback_auth_ok(authorization):
        return JSONResponse({"message": "unauthorised", "success": False}, status_code=401)

    raw = await request.body()
    body: Any
    try:
        body = json.loads(raw.decode("utf-8") or "{}")
    except (UnicodeDecodeError, json.JSONDecodeError):
        # Fall back to a form post.
        form = parse_qs(raw.decode("utf-8", errors="replace"))
        body = {key: values[0] for key, values in form.items() if values}
        if "jsonpayload" in body:
            try:
                body = {"jsonpayload": json.loads(body["jsonpayload"])}
            except json.JSONDecodeError:
                pass

    try:
        result = _payments().handle_callback(token, body)
    except ValueError as exc:
        return JSONResponse({"message": str(exc), "success": False}, status_code=400)
    except PaymentError as exc:
        return JSONResponse(
            {"message": exc.message, "success": False}, status_code=exc.status_code
        )
    return JSONResponse(result)


# ------------------------------------------------------------------ admin API


@router.get("/api/v1/admin/payments/config")
def admin_payment_config(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    """What live payments still need. Lists setting names, never their values."""
    _admin(x_admin_token, x_admin_actor)
    missing = _missing_payment_settings()
    base = (settings.public_base_url or "").rstrip("/")
    return {
        "mode": settings.payments_mode,
        "ready": not missing,
        "missing": missing,
        "gateway": settings.intouch_base_url,
        "callbackUrl": f"{base}/api/v1/payments/intouch/callback/<secret per payment>"
        if base
        else None,
        "callbackBasicAuth": bool(settings.intouch_callback_username),
    }


@router.get("/api/v1/admin/payments")
def admin_payments(
    limit: int = 200,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor)
    return {"payments": _payments().list_payments(limit=limit)}


@router.post("/api/v1/admin/payments/{payment_id}/mark-paid")
def admin_mark_paid(
    payment_id: str,
    body: MarkPaidBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor)
    try:
        return _payments().admin_mark_paid(payment_id, reference=body.reference, actor=actor)
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.get("/api/v1/admin/coupons")
def admin_coupons(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor)
    return {"coupons": _payments().list_coupons()}


@router.post("/api/v1/admin/coupons")
def admin_create_coupon(
    body: CouponBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor)
    try:
        return _payments().create_coupon(
            code=body.code,
            percent_off=body.percentOff,
            max_uses=body.maxUses,
            valid_from=body.validFrom,
            valid_until=body.validUntil,
            notes=body.notes,
            actor=actor,
        )
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.post("/api/v1/admin/coupons/{coupon_id}/{action}")
def admin_toggle_coupon(
    coupon_id: str,
    action: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor)
    if action not in ("activate", "deactivate"):
        raise HTTPException(status_code=404, detail="Not found")
    try:
        return _payments().set_coupon_active(coupon_id, action == "activate")
    except PaymentError as exc:
        raise _fail(exc) from exc
