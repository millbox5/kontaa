from __future__ import annotations

import hmac
from functools import lru_cache

from fastapi import APIRouter, Header, HTTPException, Request

from app.backend import validate_licence
from app.licensing import errors as E
from app.licensing.errors import LicenceFailure
from app.licensing.service import LicenceService
from app.licensing.tokens import TokenSigner
from app.models.wire import (
    WpLicenceActivateBody,
    WpLicenceCodeBody,
    WpLicenceDeviceBody,
    WpLicenceExtendBody,
    WpLicenceSeatsBody,
    WpLicenceHeartbeatBody,
    WpLicenceIssueBody,
    WpLicenceIssueResponse,
    WpLicenceReasonBody,
    WpLicenceSessionResponse,
    WpLicenceValidateBody,
    WpLicenceValidateResponse,
)
from app.settings import settings

router = APIRouter(tags=["licence"])


@lru_cache(maxsize=1)
def _service() -> LicenceService:
    return LicenceService()


def _ip(request: Request) -> str:
    forwarded = request.headers.get("x-forwarded-for", "")
    if forwarded:
        return forwarded.split(",", 1)[0].strip()
    return request.client.host if request.client else ""


def _admin(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> str:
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


# ------------------------------------------------------------- client API


@router.post("/api/v1/licence/activate", response_model=WpLicenceSessionResponse)
def licence_activate(
    body: WpLicenceActivateBody, request: Request
) -> WpLicenceSessionResponse:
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
) -> WpLicenceIssueResponse:
    actor = _admin(x_admin_token, x_admin_actor)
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
    return WpLicenceIssueResponse(**result)


@router.get("/api/v1/admin/licences")
def admin_list(
    limit: int = 200,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict:
    _admin(x_admin_token, x_admin_actor)
    return {"licences": _service().list_licences(limit=limit)}


@router.get("/api/v1/admin/licences/{licence_id}")
def admin_get(
    licence_id: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict:
    _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    actor = _admin(x_admin_token, x_admin_actor)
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
) -> dict:
    _admin(x_admin_token, x_admin_actor)
    return {"events": _service().events(licence_id=licence_id, limit=limit)}


@router.get("/api/v1/admin/licence-public-key")
def admin_public_key(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
) -> dict:
    _admin(x_admin_token, x_admin_actor)
    return {"publicKeyPem": TokenSigner().public_key_pem()}


# ------------------------------------------------------------- legacy API


@router.post("/api/v1/licence/validate", response_model=WpLicenceValidateResponse)
def licence_validate(body: WpLicenceValidateBody) -> WpLicenceValidateResponse:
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
