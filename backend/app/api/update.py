from __future__ import annotations

from urllib.parse import quote

from typing import Any

from fastapi import APIRouter, Header, HTTPException, Query, Request
from fastapi.responses import FileResponse
from pydantic import BaseModel

from app import release_admin
from app.api.licence import _admin

from app.models.wire import WpUpdateInfoResponse
from app.updates import find_release, is_newer, latest_for, normalize_platform

router = APIRouter(tags=["app-update"])


@router.get("/api/v1/app/update", response_model=WpUpdateInfoResponse)
def app_update(
    platform: str = Query(description="windows, linux, macos, android or ios"),
    current_version: str = Query(default="0.0.0", alias="currentVersion"),
) -> WpUpdateInfoResponse:
    """Tell the caller whether a newer build is published for its platform.

    When no file is published, or the published version is not newer than the
    caller's, the response is an explicit "you are up to date" rather than an
    error, so the client can say so without special-casing a 404.
    """
    canonical = normalize_platform(platform)
    release = latest_for(platform)

    if release is None or not is_newer(release.version, current_version):
        return WpUpdateInfoResponse(
            upToDate=True,
            platform=canonical,
            currentVersion=current_version,
            latestVersion=release.version if release is not None else None,
            message="You are on the latest update.",
        )

    return WpUpdateInfoResponse(
        upToDate=False,
        platform=canonical,
        currentVersion=current_version,
        latestVersion=release.version,
        downloadUrl=f"/api/v1/app/download?file={quote(release.filename)}",
        filename=release.filename,
        size=release.size,
        sha256=release.sha256(),
        publishedAt=release.published_at,
        message=f"Version {release.version} is available.",
    )


@router.get("/api/v1/app/download")
def app_download(file: str = Query(description="release file name")) -> FileResponse:
    """Stream a published release. The file name must be an exact, safe match."""
    release = find_release(file)
    if release is None:
        raise HTTPException(status_code=404, detail="That update was not found.")

    return FileResponse(
        release.path,
        media_type="application/octet-stream",
        filename=release.filename,
    )


# ------------------------------------------------------------------ admin API
#
# Publishing builds from the admin panel. Installed apps pick up the highest
# version for their platform at their next check (start-up, then every few
# hours) and update themselves.


def _release_failure(exc: release_admin.ReleaseError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


@router.get("/api/v1/admin/releases")
def admin_releases(
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    return {
        "releases": release_admin.list_releases(),
        "platforms": {k: list(v) for k, v in release_admin.EXTENSIONS.items()},
        "githubImport": bool(release_admin.settings.github_releases_repo),
    }


@router.put("/api/v1/admin/releases")
async def admin_upload_release(
    request: Request,
    version: str,
    platform: str,
    filename: str = "",
    sha256: str | None = None,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Stores the request body as the build for [platform] at [version].

    The file is renamed to what the update server recognises, so the operator
    can upload the CI's kontaa-windows-x64.zip as it is.
    """
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        name = release_admin.release_name(
            version, platform, release_admin.extension_of(filename)
        )
        return await release_admin.save_stream(
            name, request.stream(), expected_sha256=sha256
        )
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc


class ImportBody(BaseModel):
    tag: str


class ChunkedStartBody(BaseModel):
    version: str
    platform: str
    filename: str
    total: int
    sha256: str | None = None


@router.post("/api/v1/admin/releases/chunked")
def admin_start_chunked(
    body: ChunkedStartBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Opens a chunked upload for a build too large for one request.

    The ingress in front of this service refuses bodies over its own limit
    (413), which is smaller than an Android APK. CI and the panel send the file
    in pieces and call finish once every byte has arrived.
    """
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        job = release_admin.start_chunked(
            body.version,
            body.platform,
            body.filename,
            body.total,
            expected_sha256=body.sha256,
        )
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc
    return job.to_json()


@router.put("/api/v1/admin/releases/chunked/{upload_id}")
async def admin_upload_chunk(
    upload_id: str,
    request: Request,
    offset: int = Query(description="bytes already received"),
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        job = await release_admin.append_chunk(upload_id, offset, request.stream())
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc
    return job.to_json()


@router.post("/api/v1/admin/releases/chunked/{upload_id}/finish")
def admin_finish_chunked(
    upload_id: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return release_admin.finish_chunked(upload_id)
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc


class DownloadBody(BaseModel):
    url: str
    version: str
    platform: str
    sha256: str | None = None


@router.post("/api/v1/admin/releases/download")
async def admin_download_release(
    body: DownloadBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Starts a server-side download of a build from a URL.

    Returns a job id at once; the panel polls the status route below so the
    file is never pulled through the operator's browser.
    """
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        job = release_admin.start_download(
            body.url,
            body.version,
            body.platform,
            expected_sha256=body.sha256,
        )
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc
    return job.to_json()


@router.get("/api/v1/admin/releases/download/{job_id}")
def admin_download_status(
    job_id: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    job = release_admin.find_download_job(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="That download is not running.")
    return job.to_json()


@router.post("/api/v1/admin/releases/import")
async def admin_import_release(
    body: ImportBody,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return await release_admin.import_github_release(body.tag)
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc


@router.delete("/api/v1/admin/releases/{filename}")
def admin_delete_release(
    filename: str,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        release_admin.delete_release(filename)
    except release_admin.ReleaseError as exc:
        raise _release_failure(exc) from exc
    return {"ok": True}
