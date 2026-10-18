from __future__ import annotations

from urllib.parse import quote

from fastapi import APIRouter, HTTPException, Query
from fastapi.responses import FileResponse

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
