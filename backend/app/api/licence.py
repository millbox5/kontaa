from __future__ import annotations

import base64
import hmac
import json
import logging
import uuid
from datetime import datetime, timedelta, timezone
from functools import lru_cache

from fastapi import APIRouter, Header, HTTPException, Request

from app import db, pocketbase
from app.backend import validate_licence
from app.licence_registry import PLAN_LABELS
from app.licensing import errors as E
from app.licensing.activation import ActivationError, ActivationService
from app.licensing.errors import LicenceFailure
from app.licensing.issues import IssueStoreUnavailable, MySqlIssueStore
from app.licensing.service import LicenceService
from app.licensing.tokens import TokenSigner
from app.models.wire import (
    WpLicenceActivateBody,
    WpLicenceCheckInBody,
    WpLicenceCheckInResponse,
    WpLicenceCodeBody,
    WpLicenceDeviceBody,
    WpLicenceExtendBody,
    WpLicenceSeatsBody,
    WpLicenceHeartbeatBody,
    WpLicenceIssueBody,
    WpLicenceIssueResponse,
    WpLicencePairRedeemBody,
    WpLicencePairStartBody,
    WpLicencePairStartResponse,
    WpLicenceReasonBody,
    WpLicenceSessionResponse,
    WpLicenceValidateBody,
    WpLicenceValidateResponse,
    WpSupportIssueStatusBody,
    WpSupportResolveSchoolBody,
)
from app.services import email_sender
from app.settings import settings

log = logging.getLogger(__name__)

router = APIRouter(tags=["licence"])


@lru_cache(maxsize=1)
def _service() -> LicenceService:
    return LicenceService()


@lru_cache(maxsize=1)
def _issues() -> MySqlIssueStore:
    return MySqlIssueStore()


def _ip(request: Request) -> str:
    forwarded = request.headers.get("x-forwarded-for", "")
    if forwarded:
        return forwarded.split(",", 1)[0].strip()
    return request.client.host if request.client else ""


def _friendly_date(value: object) -> str:
    try:
        return (
            datetime.fromisoformat(str(value).replace("Z", "+00:00"))
            .strftime("%d %B %Y")
            .lstrip("0")
        )
    except (TypeError, ValueError):
        return str(value or "")


def _admin(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None),
) -> str:
    if isinstance(authorization, str) and authorization.strip():
        from app.api.admin_auth import require_admin

        principal = require_admin(authorization)
        return principal.email

    expected = settings.licence_admin_token
    if not expected:
        raise HTTPException(
            status_code=503,
            detail="The licence admin API is disabled (LICENCE_ADMIN_TOKEN is empty).",
        )
    if not x_admin_token or not hmac.compare_digest(x_admin_token, expected):
        raise HTTPException(status_code=401, detail="Invalid admin token.")
    return (x_admin_actor or "admin").strip()[:191] or "admin"


def _admin_failure(exc: LicenceFailure) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


def _session_failure(exc: LicenceFailure) -> WpLicenceSessionResponse:
    return WpLicenceSessionResponse(
        accepted=False,
        error=exc.code,
        message=exc.message,
    )


# ------------------------------------------------------- full-access mode
#
# Licensing is being retired. When ``LICENCE_FULL_ACCESS`` is on, every client
# licence endpoint returns a permissive, accepted answer before any PocketBase
# or licence-database logic runs, so no school is ever blocked. Sessions are
# still real, Ed25519-signed tokens the app verifies and accepts, but they are
# minted for a "lifetime" licence that never expires.

_FULL_ACCESS_FEATURES = ["core", "reports", "sync", "multi_store", "audit"]
_FULL_ACCESS_SEATS = 999
# Far-future "lifetime" expiry; LicenceService._duration_label() labels any
# expiry in year >= 9000 as "lifetime".
_LIFETIME = datetime(9999, 12, 31, 23, 59, 59, tzinfo=timezone.utc)


def _iso(value: datetime) -> str:
    return value.astimezone(timezone.utc).replace(microsecond=0).isoformat().replace(
        "+00:00", "Z"
    )


def _full_access_licence_summary(school_code: str) -> dict:
    now = datetime.now(timezone.utc)
    return {
        "licenceId": "KON-FULLACCESS",
        "schoolCode": school_code or "",
        "schoolName": school_code or "Kontaa",
        "plan": "premium",
        "planCode": None,
        "seats": _FULL_ACCESS_SEATS,
        "issuedAt": _iso(now),
        "expiresAt": _iso(_LIFETIME),
        "status": "active",
        "durationLabel": "lifetime",
        "features": list(_FULL_ACCESS_FEATURES),
        "seatsUsed": 1,
        "seatsAvailable": _FULL_ACCESS_SEATS - 1,
    }


def _full_access_session(
    *, school_code: str, fingerprint: str, app_version: str = ""
) -> WpLicenceSessionResponse:
    """A signed, never-expiring session so the app stays fully writable."""
    now = datetime.now(timezone.utc)
    # Keep the token itself long-lived too, so the app never has to re-check in
    # just because a short token lapsed (heartbeats are still short-circuited).
    token_expires = now + timedelta(days=3650)
    jti = uuid.uuid4().hex
    payload = {
        "licence_id": "KON-FULLACCESS",
        "school_id": school_code or "",
        "school_name": school_code or "Kontaa",
        "plan": "premium",
        "seats": _FULL_ACCESS_SEATS,
        "issued_at": _iso(now),
        "expires_at": _iso(_LIFETIME),
        "duration_label": "lifetime",
        "machine_id": fingerprint or "",
        "issued_to": "",
        "notes": "full-access",
        "features": list(_FULL_ACCESS_FEATURES),
        "device_fingerprint": fingerprint or "",
        "device_id": fingerprint or "full-access",
        "seat_id": "",
        "app_version": app_version,
        "state": "active",
        "jti": jti,
        "iat": int(now.timestamp()),
        "nbf": int(
            (now - timedelta(seconds=settings.licence_clock_skew_seconds)).timestamp()
        ),
        "exp": int(token_expires.timestamp()),
        "server_time": _iso(now),
    }
    try:
        token = TokenSigner().sign(payload)
    except Exception:  # noqa: BLE001 - no signing key configured on this host
        # The app's live gate is the check-in endpoint, not this signed-token
        # path, so grant access without a token rather than failing the call.
        log.warning("Full-access session issued without a signed token (no key).")
        token = None
    _, refresh = _refresh_pair()
    return WpLicenceSessionResponse(
        accepted=True,
        message="",
        token=token,
        refreshToken=refresh,
        tokenExpiresAt=_iso(token_expires),
        serverTime=_iso(now),
        heartbeatIntervalSeconds=int(settings.licence_heartbeat_interval_seconds),
        heartbeatGraceSeconds=int(settings.licence_heartbeat_grace_seconds),
        licence=_full_access_licence_summary(school_code),
    )


def _refresh_pair() -> tuple[str, str]:
    raw = uuid.uuid4().hex + uuid.uuid4().hex
    return raw, raw


# ------------------------------------------------------------- client API


def _bearer(value: str | None) -> str:
    raw = (value or "").strip()
    if raw.lower().startswith("bearer "):
        return raw[7:].strip()
    return raw


def _token_user_id(token: str) -> str:
    """PocketBase's token carries the user id; keep older clients working."""
    try:
        body = token.split(".")[1]
        padded = body + "=" * ((4 - len(body) % 4) % 4)
        payload = json.loads(base64.urlsafe_b64decode(padded))
        return str(payload.get("id") or "")
    except (IndexError, ValueError, TypeError):
        return ""


@router.post("/api/v1/licence/checkin", response_model=WpLicenceCheckInResponse)
def licence_checkin(
    body: WpLicenceCheckInBody,
    authorization: str | None = Header(default=None, alias="Authorization"),
    request: Request = None,  # type: ignore[assignment]  # FastAPI injects it; direct calls may omit it
) -> WpLicenceCheckInResponse:
    """Answer whether this school may write, and count this computer's seat.

    HTTP 200 is deliberate even for an inactive school or a full seat list:
    the app needs the school code, seat counts and reason so it can show a
    useful screen rather than a generic network error.
    """
    if settings.licence_full_access:
        # No licence server any more — the only gate is the admin activate/
        # deactivate switch. The school (or the signed-in account) is allowed
        # unless an operator has explicitly turned it off in the web admin.
        blocked = db.school_deactivated(body.schoolCode or "")
        if not blocked:
            token = _bearer(authorization)
            user_id = _token_user_id(token) if token else ""
            if user_id and db.user_deactivated(user_id):
                blocked = True
        if blocked:
            return WpLicenceCheckInResponse(
                active=False,
                seats=_FULL_ACCESS_SEATS,
                used=1,
                schoolCode=body.schoolCode or "",
                plan="premium",
                reason="deactivated",
                message=(
                    "This account has been deactivated by the administrator. "
                    "Please contact your supplier to restore access."
                ),
                serverTime=datetime.now(timezone.utc),
            )
        return WpLicenceCheckInResponse(
            active=True,
            seats=_FULL_ACCESS_SEATS,
            used=1,
            schoolCode=body.schoolCode or "",
            plan="premium",
            reason="",
            message="",
            serverTime=datetime.now(timezone.utc),
        )
    if not pocketbase.enabled():
        raise HTTPException(
            status_code=503,
            detail=(
                "PocketBase activation is not configured on the licensing server. "
                "Set PB_URL and PB_ADMIN_EMAIL/PB_ADMIN_PASSWORD (or PB_ADMIN_TOKEN)."
            ),
        )
    token = _bearer(authorization)
    if not token:
        raise HTTPException(status_code=401, detail="Sign in with the school account.")
    # The app's local user id is not a PocketBase record id, so never trust
    # ``body.userId`` here: the signed token names the PocketBase account.
    user_id = _token_user_id(token)
    if not user_id:
        raise HTTPException(status_code=401, detail="The school account could not be read.")

    try:
        result = ActivationService(pocketbase.client(), issues=_issues()).check_in(
            ip=_ip(request) if request is not None else "",
            user_id=user_id,
            token=token,
            school_code=body.schoolCode,
            install_id=body.installId,
            machine_id=body.machineId,
            device_label=body.deviceLabel,
            app_version=body.appVersion,
            kind=body.kind,
        )
    except pocketbase.PocketBaseAuthError as exc:
        raise HTTPException(status_code=401, detail=str(exc)) from exc
    except ActivationError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except pocketbase.PocketBaseError as exc:
        log.exception("Licence check-in could not reach PocketBase")
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    return WpLicenceCheckInResponse(**result)


@router.post("/api/v1/licence/activate", response_model=WpLicenceSessionResponse)
def licence_activate(
    body: WpLicenceActivateBody, request: Request
) -> WpLicenceSessionResponse:
    if settings.licence_full_access:
        return _full_access_session(
            school_code="",
            fingerprint=body.deviceFingerprint or body.machineId,
            app_version=body.appVersion,
        )
    try:
        result = _service().activate(
            code=body.code,
            fingerprint=body.deviceFingerprint or body.machineId,
            machine_id=body.machineId,
            device_name=body.deviceName,
            install_id=body.installId,
            app_version=body.appVersion,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        return _session_failure(exc)
    return WpLicenceSessionResponse(**result)


@router.post("/api/v1/licence/heartbeat", response_model=WpLicenceSessionResponse)
def licence_heartbeat(
    body: WpLicenceHeartbeatBody, request: Request
) -> WpLicenceSessionResponse:
    if settings.licence_full_access:
        return _full_access_session(
            school_code="",
            fingerprint=body.deviceFingerprint or body.machineId,
            app_version=body.appVersion,
        )
    try:
        result = _service().heartbeat(
            refresh_token=body.refreshToken,
            fingerprint=body.deviceFingerprint or body.machineId,
            machine_id=body.machineId,
            app_version=body.appVersion,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        return _session_failure(exc)
    return WpLicenceSessionResponse(**result)


@router.post("/api/v1/licence/pair", response_model=WpLicencePairStartResponse)
def licence_pair_start(
    body: WpLicencePairStartBody, request: Request
) -> WpLicencePairStartResponse:
    """A one-time QR code an activated computer shows to a phone."""
    try:
        result = _service().start_pairing(
            refresh_token=body.refreshToken,
            fingerprint=body.deviceFingerprint or body.machineId,
            machine_id=body.machineId,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        return WpLicencePairStartResponse(
            accepted=False, error=exc.code, message=exc.message
        )
    return WpLicencePairStartResponse(**result)


@router.post(
    "/api/v1/licence/pair/redeem", response_model=WpLicenceSessionResponse
)
def licence_pair_redeem(
    body: WpLicencePairRedeemBody, request: Request
) -> WpLicenceSessionResponse:
    """Activates a phone on the licence of the computer whose QR it scanned."""
    if settings.licence_full_access:
        return _full_access_session(
            school_code="",
            fingerprint=body.deviceFingerprint or body.machineId,
            app_version=body.appVersion,
        )
    try:
        result = _service().redeem_pairing(
            pair_token=body.pairToken,
            fingerprint=body.deviceFingerprint or body.machineId,
            machine_id=body.machineId,
            device_name=body.deviceName,
            install_id=body.installId,
            app_version=body.appVersion,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        return _session_failure(exc)
    return WpLicenceSessionResponse(**result)


@router.get("/api/v1/licence/config")
def licence_config() -> dict[str, int | str]:
    return {
        "tokenTtlSeconds": settings.licence_token_ttl_seconds,
        "heartbeatIntervalSeconds": settings.licence_heartbeat_interval_seconds,
        "heartbeatGraceSeconds": settings.licence_heartbeat_grace_seconds,
        "clockSkewSeconds": settings.licence_clock_skew_seconds,
    }


# -------------------------------------------------------------- admin API


@router.post(
    "/api/v1/admin/licences",
    response_model=WpLicenceIssueResponse,
    dependencies=[],
)
def admin_issue(
    body: WpLicenceIssueBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> WpLicenceIssueResponse:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        result = _service().issue(
            school_code=body.schoolCode,
            school_name=body.schoolName,
            plan=body.plan,
            seats=body.seats,
            issued_to=body.issuedTo,
            notes=body.notes,
            valid_from=body.validFrom,
            valid_until=body.validUntil,
            duration_days=body.durationDays,
            duration_seconds=body.durationSeconds,
            actor=actor,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc

    if body.email.strip() and result.get("codes"):
        try:
            email_sender.send_licence_email(
                email=body.email,
                school_name=result["licence"].get("schoolName") or body.schoolName,
                codes=[item["code"] for item in result["codes"]],
                plan=PLAN_LABELS.get(body.plan, body.plan.title()),
                expires_on=_friendly_date(result["licence"].get("expiresAt")),
                context="issued",
            )
        except Exception:  # noqa: BLE001 - issuing succeeded; mail is best-effort
            log.exception("Could not email licence codes to %s", body.email)
    return WpLicenceIssueResponse(**result)


@router.get("/api/v1/admin/licences")
def admin_list(
    limit: int = 200,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {"licences": _service().list_licences(limit=limit)}


@router.get("/api/v1/admin/licences/{licence_id}")
def admin_get(
    licence_id: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().get_licence(licence_id)
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/revoke")
def admin_revoke(
    licence_id: str,
    body: WpLicenceReasonBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().revoke_licence(
            licence_id, reason=body.reason, actor=actor, ip=_ip(request)
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/suspend")
def admin_suspend(
    licence_id: str,
    body: WpLicenceReasonBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().suspend_licence(
            licence_id, reason=body.reason, actor=actor, ip=_ip(request)
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/resume")
def admin_resume(
    licence_id: str,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().resume_licence(licence_id, actor=actor, ip=_ip(request))
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/extend")
def admin_extend(
    licence_id: str,
    body: WpLicenceExtendBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().extend_licence(
            licence_id,
            expires_at=body.expiresAt,
            days=body.days,
            actor=actor,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/seats")
def admin_set_seats(
    licence_id: str,
    body: WpLicenceSeatsBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().set_seats(licence_id, body.seats, actor=actor, ip=_ip(request))
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/devices/{device_id}/revoke")
def admin_revoke_device(
    licence_id: str,
    device_id: str,
    body: WpLicenceReasonBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().revoke_device(
            licence_id,
            device_id,
            reason=body.reason,
            actor=actor,
            ip=_ip(request),
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/devices/{device_id}/approve")
def admin_approve_device(
    licence_id: str,
    device_id: str,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().approve_device(
            licence_id, device_id, actor=actor, ip=_ip(request)
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/codes/{code_id}/reissue")
def admin_reissue_code(
    licence_id: str,
    code_id: str,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().reissue_code(
            licence_id, code_id, actor=actor, ip=_ip(request)
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.post("/api/v1/admin/licences/{licence_id}/codes/{code_id}/revoke")
def admin_revoke_code(
    licence_id: str,
    code_id: str,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _service().revoke_code(
            licence_id, code_id, actor=actor, ip=_ip(request)
        )
    except LicenceFailure as exc:
        raise _admin_failure(exc) from exc


@router.get("/api/v1/admin/licence-events")
def admin_events(
    licence_id: str | None = None,
    limit: int = 100,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {"events": _service().events(licence_id=licence_id, limit=limit)}


@router.get("/api/v1/admin/support-issues")
def admin_support_issues(
    status: str = "open",
    limit: int = 200,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    """What schools' computers were refused, grouped per computer and reason."""
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _issues().list(status=status, limit=limit)
    except IssueStoreUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/api/v1/admin/support-issues/resolve-school")
def admin_resolve_school_issues(
    body: WpSupportResolveSchoolBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    """Close a school's open issues once the panel has fixed the cause."""
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        closed = _issues().resolve_school(
            body.schoolCode,
            reasons=body.reasons,
            actor=actor,
            resolution=body.resolution or "Fixed from the admin panel.",
        )
    except IssueStoreUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    return {"closed": closed}


@router.post("/api/v1/admin/support-issues/{issue_id}/status")
def admin_set_issue_status(
    issue_id: int,
    body: WpSupportIssueStatusBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        found = _issues().set_status(
            issue_id, status=body.status, actor=actor, resolution=body.resolution
        )
    except IssueStoreUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    if not found:
        raise HTTPException(status_code=404, detail="No such issue.")
    return {"id": issue_id, "status": body.status}


@router.get("/api/v1/admin/licence-public-key")
def admin_public_key(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return {"publicKeyPem": TokenSigner().public_key_pem()}
    except Exception as exc:  # noqa: BLE001 - no key on a full-access server
        raise HTTPException(
            status_code=503,
            detail="This server has no licence signing key: licensing is retired "
            "(LICENCE_FULL_ACCESS) and keys are no longer issued.",
        ) from exc


# ------------------------------------------------------------- legacy API


@router.post("/api/v1/licence/validate", response_model=WpLicenceValidateResponse)
def licence_validate(body: WpLicenceValidateBody) -> WpLicenceValidateResponse:
    if settings.licence_full_access:
        return WpLicenceValidateResponse(reachable=True, accepted=True, message="")
    if not settings.licence_legacy_keys_enabled:
        return WpLicenceValidateResponse(
            reachable=True,
            accepted=False,
            message="Legacy licence keys are disabled on this server.",
        )
    return validate_licence(
        licence_key=body.licenceKey,
        school_code=body.schoolCode,
        install_id=body.installId,
        machine_id=body.machineId,
        app_version=body.appVersion,
    )
