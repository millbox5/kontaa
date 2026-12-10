from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Header, HTTPException
from pydantic import BaseModel

from app import db, system_reset
from app.api.licence import _admin

router = APIRouter(tags=["admin-system"])
log = logging.getLogger("rssms.system")

#: The exact phrase the caller must send. A token alone could be replayed by a
#: script; making the request spell this out keeps an accidental call from
#: emptying the database.
CONFIRMATION = "DELETE ALL DATA"


class TruncateBody(BaseModel):
    confirm: str = ""
    note: str = ""


@router.post("/api/v1/admin/system/truncate")
def truncate_system_data(
    body: TruncateBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Deletes every school, licence, payment and synced record.

    This is the "remove the test data" switch for a fresh deployment. Plans,
    app releases and the PocketBase instance (including its superusers and
    backups) are left alone; the admin panel performs the PocketBase half.
    """
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    if body.confirm.strip() != CONFIRMATION:
        raise HTTPException(
            status_code=400,
            detail=f'Type "{CONFIRMATION}" to confirm this. Nothing was deleted.',
        )
    if not db.enabled():
        raise HTTPException(
            status_code=503,
            detail="MySQL is not configured, so there is no stored data to clear.",
        )

    deleted = system_reset.truncate_system()
    log.warning(
        "System data truncated by %s (%s): %s",
        actor,
        body.note.strip() or "no note",
        deleted,
    )
    return {"ok": True, "deleted": deleted}
