from __future__ import annotations

import json
import logging
from datetime import datetime, timedelta, timezone
from typing import Any

from fastapi import HTTPException

from app import db
from app.models.wire import (
    WpHealthResponse,
    WpLicenceValidateResponse,
    WpPullResponse,
    WpPushResult,
    WpSyncPullQuery,
    WpSyncRecord,
)
from app.licence_registry import (
    DEFAULT_GRACE_DAYS,
    STATUS_REVOKED,
    LicenceError,
    LicenceRegistry,
    parse_iso,
    read_key,
    resolve_path,
)

from app.settings import settings

log = logging.getLogger("rssms.backend")


# There is deliberately no in-memory fallback: cloud data must land in MySQL
# or the client must be told the write did not happen (the app's sync outbox
# then retries). Silently accepting records into memory made the app report a
# successful sync that evaporated on restart.


def _require_db(action: str) -> None:
    """Fail loudly with 503 when the cloud database cannot serve [action]."""
    if not db.enabled():
        raise HTTPException(
            status_code=503,
            detail=(
                f"Cloud storage is not configured (MYSQL_*); {action} cannot "
                "be served. Configure MySQL and retry."
            ),
        )


def _db_unavailable(action: str, exc: Exception) -> HTTPException:
    log.error("MySQL %s failed: %s", action, exc)
    return HTTPException(
        status_code=503,
        detail=(
            f"Could not reach the cloud database while {action}; "
            "please retry shortly."
        ),
    )


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


def _parse_payload(value: Any) -> dict[str, Any] | None:
    if value is None:
        return None
    if isinstance(value, dict):
        return value
    try:
        decoded = json.loads(value)
    except (TypeError, ValueError):
        return None
    return decoded if isinstance(decoded, dict) else {"__raw__": decoded}


def _accepted(
    record: WpSyncRecord, remote_id: int, updated_at: datetime | None = None
) -> WpPushResult:
    return WpPushResult(
        entity=record.entity,
        id=record.id,
        status="accepted",
        serverUpdatedAt=updated_at or now_utc(),
        remoteId=remote_id,
    )


def _conflict(
    record: WpSyncRecord, existing_queued: datetime, payload: dict[str, Any] | None
) -> WpPushResult:
    return WpPushResult(
        entity=record.entity,
        id=record.id,
        status="conflict",
        serverUpdatedAt=existing_queued,
        reason="A newer version of this record exists on the server.",
        payload=payload,
    )


def upsert_pushed_records(
    install_id: str,
    records: list[WpSyncRecord],
    school_code: str | None = None,
) -> list[WpPushResult]:
    """Apply pushed records in MySQL and return a verdict for each.

    MySQL is the only store: on failure this raises 503 so the client keeps
    the change queued and retries instead of believing a lost write landed.
    """
    _require_db("saving synced records")
    try:
        return _upsert_db(install_id, records, school_code=school_code)
    except HTTPException:
        raise
    except Exception as exc:  # pragma: no cover - network errors
        raise _db_unavailable("saving synced records", exc) from exc


def _mirror_record(
    install_id: str, record: WpSyncRecord, school_code: str | None = None
) -> None:
    """Keep the readable tables (schools, users) in step with pushed data.

    ``sync_records`` stays the generic sync log, but these two entities also
    live as real rows so the database can be understood directly:
    registrations land in ``schools``, accounts in ``users``, and account
    deletions remove the row again.
    """
    try:
        if record.entity == "schools":
            if record.operation == "delete":
                db.delete_school(record.id)
                return
            payload = record.payload or {}
            code = str(payload.get("code") or record.id).strip()
            name = str(payload.get("name") or "").strip()
            if code:
                db.upsert_school(code, name or code)
        elif record.entity == "users":
            if record.operation == "delete":
                db.delete_user(record.id)
                return
            payload = dict(record.payload or {})
            payload.setdefault("id", record.id)
            if str(payload.get("email") or "").strip():
                db.upsert_user(install_id, payload, school_code=school_code)
    except Exception as exc:  # pragma: no cover - network errors
        log.warning("MySQL mirror for %s failed: %s", record.entity, exc)


def _upsert_db(
    install_id: str,
    records: list[WpSyncRecord],
    school_code: str | None = None,
) -> list[WpPushResult]:
    results: list[WpPushResult] = []
    for record in records:
        existing = db.find_record(record.entity, record.id)

        _mirror_record(install_id, record, school_code=school_code)

        if existing is None:
            # A delete of something that never arrived is idempotent.
            if record.operation in ("create", "update"):
                rid = db.replace_record(
                    install_id,
                    entity=record.entity,
                    record_id=record.id,
                    operation=record.operation,
                    queued_at=record.queuedAt,
                    payload=record.payload,
                    school_code=school_code,
                )
            else:
                rid = db.remote_id(record.entity, record.id)
            results.append(_accepted(record, rid))
            continue

        if record.operation == "delete":
            db.delete_record(record.entity, record.id)
            results.append(
                _accepted(record, existing.get("remote_id") or 0)
            )
            continue

        existing_queued = _as_utc(existing["queued_at"])
        if record.operation in ("create", "update"):
            if record.queuedAt >= existing_queued:
                rid = db.replace_record(
                    install_id,
                    entity=record.entity,
                    record_id=record.id,
                    operation=record.operation,
                    queued_at=record.queuedAt,
                    payload=record.payload,
                    school_code=school_code,
                )
                results.append(_accepted(record, rid))
            else:
                results.append(
                    _conflict(
                        record,
                        existing_queued,
                        _parse_payload(existing.get("payload")),
                    )
                )
            continue

        results.append(_accepted(record, existing.get("remote_id") or 0))

    return results


def pull_changes(query: WpSyncPullQuery) -> WpPullResponse:
    """Return records changed since `since`.

    Inventory remains a shared cloud view. Accounts and roles are tenant data:
    when the client supplies ``schoolCode`` only rows stamped with that school
    are returned, so one school's administrators never appear in another.
    """
    _require_db("reading synced records")
    try:
        return _pull_db(query)
    except HTTPException:
        raise
    except Exception as exc:  # pragma: no cover - network errors
        raise _db_unavailable("reading synced records", exc) from exc


def _screen_entities(query: WpSyncPullQuery) -> list[str] | None:
    if not query.entities:
        return None
    values = [e.strip() for e in query.entities.split(",") if e.strip()]
    return values or None


def _pull_db(query: WpSyncPullQuery) -> WpPullResponse:
    rows, has_more, cursor = db.pull_records(
        since=query.since,
        entities=_screen_entities(query),
        limit=query.limit,
        school_code=query.schoolCode,
    )

    records: dict[str, list[dict[str, Any]]] = {}
    for row in rows:
        queued = _as_utc(row["queued_at"])
        records.setdefault(row["entity"], []).append(
            {
                "entity": row["entity"],
                "id": row["record_id"],
                "operation": row["operation"],
                "queuedAt": queued.isoformat(),
                "payload": _parse_payload(row.get("payload")),
            }
        )

    return WpPullResponse(
        records=records,
        cursor=cursor,
        serverVersion=settings.app_version,
        hasMore=has_more,
    )



def validate_licence(
    licence_key: str,
    school_code: str,
    install_id: str,
    machine_id: str,
    app_version: str,
) -> WpLicenceValidateResponse:
    """Verify a licence key against the admin registry.

    The client enforces expiry offline; this server-side check is the best it
    can do when a connection happens to exist. It rejects a key whose signature
    does not verify, was issued to another school, has been revoked, is bound to
    a different installation, or is past expiry plus the grace window.
    """
    if not licence_key or not school_code:
        return _reject("Missing licence key or school code.")

    try:
        payload = read_key(licence_key, settings.licence_secret)
    except LicenceError as exc:
        return _reject(str(exc))

    if payload.get("schoolCode") != school_code:
        return _reject("This licence was issued to a different school.")

    bound_machine = payload.get("machineId")
    if bound_machine and bound_machine != machine_id:
        return _reject("This licence is activated on a different computer.")

    registry = LicenceRegistry(resolve_path(settings.licence_registry))
    record = registry.find(payload.get("licenceId", ""))

    # MySQL is the durable home: any licence the CLI issued there is also
    # validated and bound against it, so activation survives losing the JSON
    # registry file.
    db_row: dict[str, Any] | None = None
    licence_id = payload.get("licenceId", "")
    if db.enabled():
        try:
            db_row = db.find_licence(licence_id)
        except Exception as exc:  # pragma: no cover - network errors
            log.warning("MySQL licence lookup failed: %s", exc)
    if record is None and db_row is not None:
        if db_row.get("status") == STATUS_REVOKED:
            return _reject(
                "This licence has been revoked. Please contact your supplier."
            )
        if db_row.get("bound_install_id") and db_row.get("bound_install_id") != install_id:
            return _reject(
                "This licence is already activated on another device."
            )
        if not db_row.get("bound_install_id"):
            try:
                db.bind_licence_to_install(licence_id, install_id, machine_id)
            except Exception as exc:  # pragma: no cover - network errors
                log.warning("MySQL licence bind failed: %s", exc)

    if record is not None:
        if record.status == STATUS_REVOKED:
            return _reject(
                "This licence has been revoked. Please contact your supplier."
            )
        if record.boundInstallId and record.boundInstallId != install_id:
            return _reject(
                "This licence is already activated on another device."
            )
        if not record.boundInstallId:
            registry.bind(record.licenceId, install_id, machine_id)
            # Mirror the binding into MySQL so the record survives locally.
            if db.enabled():
                try:
                    db.upsert_licence(record.to_dict())
                    db.bind_licence_to_install(
                        record.licenceId, install_id, machine_id
                    )
                except Exception as exc:  # pragma: no cover - network errors
                    log.warning("MySQL licence sync failed: %s", exc)

    expires = parse_iso(payload.get("expiresAt"))
    if expires is not None and now_utc() > expires + timedelta(
        days=DEFAULT_GRACE_DAYS
    ):
        return _reject(
            "This licence expired on "
            f"{expires.date().isoformat()}. Please renew it."
        )

    return WpLicenceValidateResponse(
        reachable=True,
        accepted=True,
        nonce=f"nonce-{abs(hash((licence_key, install_id))) % 1_000_000}",
        graceDays=DEFAULT_GRACE_DAYS,
        serverVersion=settings.app_version,
    )


def _reject(message: str) -> WpLicenceValidateResponse:
    return WpLicenceValidateResponse(
        reachable=True,
        accepted=False,
        message=message,
    )
