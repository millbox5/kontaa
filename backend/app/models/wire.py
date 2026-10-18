from __future__ import annotations

from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, Field, field_validator


class WpSyncRecord(BaseModel):
    """One queued change the client wants to push."""

    entity: str
    id: str
    operation: Literal["create", "update", "delete", "conflict"]
    queuedAt: datetime
    payload: dict[str, Any] | None = None

    @field_validator("payload", mode="before")
    @classmethod
    def _payload_any(cls, v: Any) -> dict[str, Any] | None:
        if v is None:
            return None
        if isinstance(v, dict):
            return v
        # Be tolerant: the client may send a list for some entities.
        if isinstance(v, list):
            return {"__list__": True, "items": v}
        return {"__raw__": v}


class WpSyncPushBody(BaseModel):
    installId: str
    protocolVersion: int
    appVersion: str
    records: list[WpSyncRecord]


class WpPushResult(BaseModel):
    entity: str
    id: str
    status: Literal["accepted", "conflict", "rejected"]
    remoteId: int | None = None
    serverUpdatedAt: datetime | None = None
    reason: str | None = None
    payload: dict[str, Any] | None = None


class WpSyncPushResponse(BaseModel):
    results: list[WpPushResult] = Field(default_factory=list)


class WpSyncPullQuery(BaseModel):
    installId: str
    limit: int = Field(default=500, ge=1, le=5000)
    since: datetime | None = None
    entities: str | None = Field(default=None, serialization_alias="entities")


class WpSyncPullResponse(BaseModel):
    records: dict[str, list[dict[str, Any]]] = Field(default_factory=dict)
    cursor: datetime | None = None
    serverVersion: str | None = None
    hasMore: bool = False


WpPullResponse = WpSyncPullResponse


class WpHealthResponse(BaseModel):
    reachable: bool
    version: str | None = None
    time: str | None = None
    message: str = ""
    database: str = ""


class WpLicenceValidateBody(BaseModel):
    licenceKey: str
    schoolCode: str
    installId: str
    machineId: str
    appVersion: str


class WpLicenceValidateResponse(BaseModel):
    reachable: bool
    accepted: bool
    nonce: str | None = None
    graceDays: int | None = None
    message: str = ""
    serverVersion: str | None = None


class WpUpdateInfoResponse(BaseModel):
    """The newest build the server can offer the calling installation."""

    upToDate: bool
    platform: str
    currentVersion: str
    latestVersion: str | None = None
    downloadUrl: str | None = None
    filename: str | None = None
    size: int | None = None
    sha256: str | None = None
    publishedAt: str | None = None
    notes: str | None = None
    message: str = ""
