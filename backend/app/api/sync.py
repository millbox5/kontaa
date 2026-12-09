"""Sync endpoints — the engine-backed replacement for the PocketBase routes.

These serve the exact HTTP contract the Flutter app used against PocketBase's
``/api/v1/sync/push`` and ``/api/v1/sync/pull`` (see ``pb_hooks/sync_api.pb.js``),
so cutting over is only a base-URL change on the client:

* push  — body ``{records:[{entity,id,operation,payload}], installId, ...}`` →
  ``{results:[{entity,id,status,reason?}]}``
* pull  — query ``since,entities,schema,limit,installId,...`` →
  ``{records:{entity:[row,...]}, cursor, hasMore, serverVersion}``

Auth is the bearer token from sign-in; the optional ``X-Kontaa-Session`` header
is the device seat.
"""

from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, HTTPException, Request

from app import db
from app.api.realtime import hub
from app.settings import settings
from app.sync import auth as sync_auth
from app.sync import engine

log = logging.getLogger("rssms.sync")
router = APIRouter(tags=["sync"])


def _require_db() -> None:
    if not db.enabled():
        raise HTTPException(
            status_code=503,
            detail="Cloud storage is not configured (MYSQL_*). Configure MySQL and retry.",
        )


def _auth_or_503(conn: Any, request: Request) -> tuple[dict, dict]:
    try:
        return sync_auth.require_active_user(conn, request.headers.get("authorization"))
    except sync_auth.AuthError as exc:
        raise HTTPException(status_code=exc.status, detail=exc.message) from exc


@router.post("/api/v1/sync/push")
async def sync_push(request: Request) -> dict[str, Any]:
    _require_db()
    body = await request.json()
    if not isinstance(body, dict):
        body = {}
    records = body.get("records")
    records = records if isinstance(records, list) else []

    results: list[dict[str, Any]] = []
    frames: list[dict[str, Any]] = []
    school = ""
    try:
        with db.connection() as conn:
            auth, _user = _auth_or_503(conn, request)
            school = auth["school"]
            try:
                sync_auth.seat_check(conn, auth, request.headers.get("x-kontaa-session"))
            except sync_auth.AuthError as exc:
                raise HTTPException(status_code=exc.status, detail=exc.message) from exc

            for item in records:
                if not isinstance(item, dict):
                    continue
                entity = str(item.get("entity") or "")
                record_id = str(item.get("id") or "")
                operation = str(item.get("operation") or "update")
                payload = item.get("payload") if isinstance(item.get("payload"), dict) else {}
                conn.begin()
                try:
                    effective = engine.push_one(conn, auth, entity, payload, operation)
                    conn.commit()
                    results.append({"entity": entity, "id": record_id, "status": "accepted"})
                    frames.append(
                        {
                            "collection": entity,
                            "recordId": effective or record_id,
                            "action": "delete" if operation == "delete" else "update",
                        }
                    )
                except engine.SyncError as exc:
                    conn.rollback()
                    results.append(
                        {"entity": entity, "id": record_id, "status": "rejected", "reason": str(exc)}
                    )
                except Exception as exc:  # unexpected: reject this one, keep going
                    conn.rollback()
                    log.exception("push failed for %s/%s", entity, record_id)
                    results.append(
                        {"entity": entity, "id": record_id, "status": "rejected", "reason": str(exc)}
                    )

            # Device presence must never fail the sync itself.
            try:
                conn.begin()
                engine.touch_device(
                    conn,
                    auth,
                    str(body.get("installId") or ""),
                    str(body.get("machineId") or ""),
                    str(body.get("deviceLabel") or ""),
                    str(body.get("appVersion") or ""),
                    False,
                )
                conn.commit()
            except Exception:
                conn.rollback()
    except HTTPException:
        raise
    except Exception as exc:  # pragma: no cover - db/network errors
        raise HTTPException(
            status_code=503, detail=f"Could not reach the cloud database while syncing: {exc}"
        ) from exc

    if frames and school:
        hub.broadcast(school, frames)
    return {"results": results}


@router.get("/api/v1/sync/pull")
async def sync_pull(request: Request) -> dict[str, Any]:
    _require_db()
    q = request.query_params
    limit = min(1000, max(1, engine.as_int(q.get("limit")) or 500))
    entities = [e.strip() for e in (q.get("entities") or "").split(",") if e.strip()]
    schema = engine.as_int(q.get("schema"))

    try:
        with db.connection() as conn:
            auth, _user = _auth_or_503(conn, request)
            try:
                sync_auth.seat_check(conn, auth, request.headers.get("x-kontaa-session"))
            except sync_auth.AuthError as exc:
                raise HTTPException(status_code=exc.status, detail=exc.message) from exc

            page = engine.pull_all(conn, auth, entities, q.get("since") or "", limit, schema)

            try:
                engine.touch_device(
                    conn,
                    auth,
                    str(q.get("installId") or ""),
                    str(q.get("machineId") or ""),
                    str(q.get("deviceLabel") or ""),
                    str(q.get("appVersion") or ""),
                    True,
                )
            except Exception:
                pass
    except HTTPException:
        raise
    except Exception as exc:  # pragma: no cover - db/network errors
        raise HTTPException(
            status_code=503, detail=f"Could not reach the cloud database while syncing: {exc}"
        ) from exc

    return {
        "records": page["records"],
        "cursor": page["cursor"],
        "hasMore": page["hasMore"],
        "serverVersion": settings.app_version,
    }
