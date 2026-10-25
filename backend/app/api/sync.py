from __future__ import annotations

from typing import Sequence

from fastapi import APIRouter, Query

from app.backend import pull_changes, upsert_pushed_records
from app.models.wire import WpSyncPushBody, WpSyncPushResponse, WpSyncPullQuery, WpSyncPullResponse

router = APIRouter(tags=["sync"])


@router.post("/api/v1/sync/push", response_model=WpSyncPushResponse)
def sync_push(body: WpSyncPushBody) -> WpSyncPushResponse:
    results = upsert_pushed_records(
        body.installId, body.records, school_code=body.schoolCode
    )
    return WpSyncPushResponse(results=results)


@router.get("/api/v1/sync/pull", response_model=WpSyncPullResponse)
def sync_pull(
    install_id: str = Query(alias="installId"),
    limit: int = Query(default=500, ge=1, le=5000),
    since: str | None = Query(default=None, alias="since"),
    entities: str | None = Query(default=None, alias="entities"),
    school_code: str | None = Query(default=None, alias="schoolCode"),
) -> WpSyncPullResponse:
    from datetime import datetime

    since_dt: datetime | None = None
    if since is not None and since.strip() != "":
        try:
            since_dt = datetime.fromisoformat(since)
        except ValueError:
            since_dt = None

    entity_list: Sequence[str] | None = None
    if entities is not None and entities.strip() != "":
        entity_list = [e.strip() for e in entities.split(",") if e.strip() != ""]

    query = WpSyncPullQuery(
        installId=install_id,
        limit=limit,
        since=since_dt,
        entities=",".join(entity_list) if entity_list else None,
        schoolCode=school_code,
    )
    return pull_changes(query)
