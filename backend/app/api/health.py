from __future__ import annotations

from fastapi import APIRouter

from app import db
from app.models.wire import WpHealthResponse
from app.settings import settings

router = APIRouter(tags=["health"])


@router.get("/api/v1/health", response_model=WpHealthResponse)
def health(*, version: str = "0.1.0") -> WpHealthResponse:
    from datetime import datetime, timezone

    if db.enabled():
        database = (
            f"mysql:{settings.mysql_host}:{settings.mysql_port}/"
            f"{settings.mysql_database}"
            if db.ping()
            else "mysql:unreachable"
        )
    else:
        database = "memory"

    return WpHealthResponse(
        reachable=True,
        version=version,
        time=datetime.now(timezone.utc).isoformat(),
        message="OK",
        database=database,
    )
