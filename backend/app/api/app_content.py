"""The dashboard illustration and announcements the admin panel pushes to the app.

App (no sign-in needed; nothing here is secret):

    GET /api/v1/app/content?school=<code>   illustration + live announcements
    GET /api/v1/app/illustration?v=<ver>    the image, cacheable forever

Admin (X-Admin-Token):

    GET    /api/v1/admin/content
    PUT    /api/v1/admin/content/illustration       raw image body
    PATCH  /api/v1/admin/content/illustration       {alt?, enabled?}
    DELETE /api/v1/admin/content/illustration
    POST   /api/v1/admin/content/announcements
    PUT    /api/v1/admin/content/announcements/<id>
    DELETE /api/v1/admin/content/announcements/<id>
"""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import FileResponse
from pydantic import BaseModel

from app import app_content as content
from app.api._admin import admin_actor
from app.settings import settings

router = APIRouter(tags=["app-content"])


def _failure(exc: content.ContentError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


# --------------------------------------------------------------------------- #
# App-facing
# --------------------------------------------------------------------------- #


@router.get("/api/v1/app/content")
def app_content(school: str = Query(default="", max_length=64)) -> dict[str, Any]:
    illustration = content.get_illustration()
    if illustration is not None and not illustration["enabled"]:
        illustration = None
    if illustration is not None:
        illustration = {
            key: illustration[key] for key in ("version", "format", "alt", "path", "updatedAt")
        }
    return {
        "illustration": illustration,
        "announcements": content.live_announcements(school),
        # The app polls; this tells it how often, so it can change server-side.
        "refreshSeconds": 300,
    }


@router.get("/api/v1/app/illustration")
def app_illustration(v: str = Query(default="")) -> FileResponse:
    found = content.illustration_file()
    if found is None:
        raise HTTPException(status_code=404, detail="No illustration is published.")
    path, media = found
    current = content.get_illustration()
    # A versioned URL never changes content, so it may be cached for good.
    immutable = bool(current) and v == current["version"]  # type: ignore[index]
    return FileResponse(
        path,
        media_type=media,
        headers={
            "Cache-Control": "public, max-age=31536000, immutable" if immutable else "no-cache",
            "X-Content-Type-Options": "nosniff",
            # An SVG opened directly in a browser must not run anything.
            "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox",
        },
    )


# --------------------------------------------------------------------------- #
# Admin
# --------------------------------------------------------------------------- #


class IllustrationPatch(BaseModel):
    alt: str | None = None
    enabled: bool | None = None


@router.get("/api/v1/admin/content")
def admin_content(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    return {
        "illustration": content.get_illustration(),
        "announcements": content.list_announcements(),
        "maxImageBytes": settings.content_image_max_bytes,
        "kinds": list(content.KINDS),
    }


@router.put("/api/v1/admin/content/illustration")
async def admin_upload_illustration(
    request: Request,
    alt: str = Query(default=""),
    actor: str = Depends(admin_actor),
) -> dict[str, Any]:
    limit = settings.content_image_max_bytes
    chunks: list[bytes] = []
    received = 0
    async for chunk in request.stream():
        received += len(chunk)
        if received > limit:
            raise HTTPException(status_code=413, detail="That image is too large.")
        chunks.append(chunk)
    try:
        return content.save_illustration(
            b"".join(chunks), request.headers.get("content-type", ""), alt=alt, actor=actor
        )
    except content.ContentError as exc:
        raise _failure(exc) from exc


@router.patch("/api/v1/admin/content/illustration")
def admin_patch_illustration(body: IllustrationPatch, actor: str = Depends(admin_actor)) -> dict[str, Any]:
    try:
        return content.update_illustration(alt=body.alt, enabled=body.enabled, actor=actor)
    except content.ContentError as exc:
        raise _failure(exc) from exc


@router.delete("/api/v1/admin/content/illustration")
def admin_delete_illustration(_actor: str = Depends(admin_actor)) -> dict[str, Any]:
    content.delete_illustration()
    return {"deleted": True}


@router.post("/api/v1/admin/content/announcements")
def admin_create_announcement(body: dict[str, Any], actor: str = Depends(admin_actor)) -> dict[str, Any]:
    try:
        return content.create_announcement(body, actor)
    except content.ContentError as exc:
        raise _failure(exc) from exc


@router.put("/api/v1/admin/content/announcements/{announcement_id}")
def admin_update_announcement(
    announcement_id: str, body: dict[str, Any], _actor: str = Depends(admin_actor)
) -> dict[str, Any]:
    try:
        return content.update_announcement(announcement_id, body)
    except content.ContentError as exc:
        raise _failure(exc) from exc


@router.delete("/api/v1/admin/content/announcements/{announcement_id}")
def admin_delete_announcement(announcement_id: str, _actor: str = Depends(admin_actor)) -> dict[str, Any]:
    try:
        content.delete_announcement(announcement_id)
    except content.ContentError as exc:
        raise _failure(exc) from exc
    return {"deleted": True}
