from __future__ import annotations

import base64
import hmac
import json
import logging
from datetime import datetime
from functools import lru_cache
from typing import Any
from urllib.parse import parse_qs

from fastapi import APIRouter, Header, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from app.api.licence import _admin, _ip, _service as _licence_service
from app.licensing.codes import AttemptLimiter
from app.licensing.errors import LicenceFailure
from app.payments import config as payment_config
from app.payments.plans import PlanError
from app.payments.service import PaymentError, PaymentService
from app.settings import settings

router = APIRouter(tags=["payments"])
log = logging.getLogger(__name__)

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
    planCode: str | None = None


class CheckoutBody(BaseModel):
    schoolCode: str
    schoolName: str
    phone: str
    email: str = ""
    months: int = 1
    couponCode: str | None = None
    refreshToken: str | None = None
    installId: str = ""
    deviceFingerprint: str = ""
    machineId: str = ""
    deviceName: str = ""
    appVersion: str = ""
    planCode: str | None = None


class StatusBody(BaseModel):
    pollToken: str
    installId: str = ""
    deviceFingerprint: str = ""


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


class PlanBody(BaseModel):
    code: str
    name: str
    tier: str = "standard"
    monthlyPrice: int
    seats: int = 1
    maxMonths: int = 12
    description: str = ""
    active: bool = True
    isDefault: bool = False
    sortOrder: int = 0


# ----------------------------------------------------------------- client API


@router.get("/api/v1/payments/plan")
def payment_plan(
    request: Request,
    schoolCode: str | None = Query(default=None, max_length=64),
) -> dict[str, Any]:
    """The plan the app should show, plus the full list for apps that let the
    school choose.

    With [schoolCode], a school that already has a licence gets its own plan
    (so a renewal is priced at the plan it is on), otherwise the default.
    """
    store = _payments().plans
    try:
        plan = _payments().plan_for_school(schoolCode)
        plans = [p.to_json() for p in store.list(active_only=True)]
    except Exception:  # database unreachable: keep quoting the configured plan
        log.exception("Plans could not be read; using the configured plan")
        from app.payments.plans import _settings_plan

        plan = _settings_plan()
        plans = [plan.to_json()]
    return {
        "plan": plan.code,
        "planName": plan.name,
        "monthlyPrice": plan.monthly_price,
        "currency": "RWF",
        "maxMonths": plan.max_months,
        "seats": plan.seats,
        "plans": plans,
        "mode": payment_config.effective_mode(),
        # True only when real mobile money requests will go out.
        "ready": not payment_config.missing(request),
    }


@router.get("/api/v1/payments/plans")
def payment_plans() -> dict[str, Any]:
    return {"plans": [p.to_json() for p in _payments().plans.list(active_only=True)]}


@router.post("/api/v1/payments/quote")
def payment_quote(body: QuoteBody) -> dict[str, Any]:
    try:
        return _payments().quote(body.months, body.couponCode, body.planCode).to_json()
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
            public_base_url=payment_config.public_base(request),
            plan_code=body.planCode,
            email=body.email,
        )
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.post("/api/v1/payments/{payment_id}/status")
def payment_status(payment_id: str, body: StatusBody) -> dict[str, Any]:
    try:
        return _payments().status(
            payment_id,
            body.pollToken,
            install_id=body.installId,
            device_fingerprint=body.deviceFingerprint,
        )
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
    """InTouchPay's payment result.

    Always acknowledged with HTTP 200 in the shape the gateway expects. A
    refusal only makes it retry, and nothing is decided on the callback's word
    alone: the payment is verified with InTouchPay's status call (or, failing
    that, trusted only when the URL carries the payment's own secret).
    """
    if not _callback_auth_ok(authorization):
        # InTouchPay does not send this login, so it cannot gate anything.
        log.info("Callback without the configured basic auth; verifying anyway")

    raw = await request.body()
    body: Any
    try:
        body = json.loads(raw.decode("utf-8") or "{}")
    except (UnicodeDecodeError, json.JSONDecodeError):
        form = parse_qs(raw.decode("utf-8", errors="replace"))
        body = {key: values[0] for key, values in form.items() if values}
    log.info("InTouchPay callback received (%d bytes)", len(raw))

    try:
        result = await run_in_threadpool(_payments().handle_callback, token, body)
    except ValueError as exc:
        log.warning("Unreadable InTouchPay callback: %s", exc)
        return JSONResponse({"message": "success", "success": True, "request_id": ""})
    except Exception:  # never make the gateway retry over our own bug
        log.exception("InTouchPay callback failed")
        return JSONResponse({"message": "success", "success": True, "request_id": ""})
    return JSONResponse(result)


class ClaimBody(BaseModel):
    installId: str
    deviceFingerprint: str


@router.post("/api/v1/payments/claim")
def payment_claim(body: ClaimBody) -> dict[str, Any]:
    """A licence this device paid for but has not activated yet, if any."""
    found = _payments().claim(
        install_id=body.installId, fingerprint=body.deviceFingerprint
    )
    return found or {"activationCode": None}


# ------------------------------------------------------------------ admin API


@router.get("/api/v1/admin/payments/config")
def admin_payment_config(
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """What live payments still need. Lists setting names, never their values."""
    _admin(x_admin_token, x_admin_actor, authorization)
    missing = payment_config.missing(request)
    base = payment_config.public_base(request)
    return {
        "mode": payment_config.effective_mode(),
        "publicBaseUrl": base or None,
        "ready": not missing,
        "missing": missing,
        "gateway": settings.intouch_base_url,
        "callbackUrl": f"{base}/api/v1/payments/intouch/callback/<secret per payment>"
        if base
        else None,
        "callbackBasicAuth": bool(settings.intouch_callback_username),
    }


@router.post("/api/v1/admin/payments/reconcile")
def admin_reconcile(
    days: int = 90,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Checks every unsettled payment of the last [days] with InTouchPay now."""
    _admin(x_admin_token, x_admin_actor, authorization)
    return _payments().reconcile_all(days=max(1, min(int(days), 365)))


@router.get("/api/v1/admin/payments")
def admin_payments(
    limit: int = 200,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {"payments": _payments().list_payments(limit=limit)}


@router.post("/api/v1/admin/payments/{payment_id}/mark-paid")
def admin_mark_paid(
    payment_id: str,
    body: MarkPaidBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _payments().admin_mark_paid(payment_id, reference=body.reference, actor=actor)
    except PaymentError as exc:
        raise _fail(exc) from exc


@router.get("/api/v1/admin/coupons")
def admin_coupons(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {"coupons": _payments().list_coupons()}


@router.post("/api/v1/admin/coupons")
def admin_create_coupon(
    body: CouponBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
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
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    if action not in ("activate", "deactivate"):
        raise HTTPException(status_code=404, detail="Not found")
    try:
        return _payments().set_coupon_active(coupon_id, action == "activate")
    except PaymentError as exc:
        raise _fail(exc) from exc


# ------------------------------------------------------------------ plans


@router.get("/api/v1/admin/plans")
def admin_plans(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {"plans": [p.to_json() for p in _payments().plans.list()]}


@router.put("/api/v1/admin/plans")
def admin_save_plan(
    body: PlanBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        plan = _payments().plans.save(body.model_dump())
    except PlanError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    log.info("Plan %s saved by %s", plan.code, actor)
    return {"plan": plan.to_json()}
