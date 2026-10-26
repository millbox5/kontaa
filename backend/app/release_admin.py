"""Publishing app builds for auto-update, from the admin panel.

Builds are plain files in the releases folder named
``rssms-<version>-<platform>.<ext>`` (see app/updates.py). Installed apps ask
``/api/v1/app/update`` and update themselves to the highest version for their
platform, so publishing is: put a correctly named file in the folder.

Ways in, all writing atomically (temporary file, then rename):

* an upload streamed from the admin panel;
* a download from a direct URL, started by the panel and polled for progress;
* an import from a GitHub release (the CI already attaches files named for
  this folder), server to server, so nothing large goes through a browser;
* deleting a build takes it out of the update offer.
"""

from __future__ import annotations

import asyncio
import hashlib
import logging
import os
import re
import tempfile
import uuid
from collections import OrderedDict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, AsyncIterator
from urllib.parse import unquote, urlparse

import httpx

from app.settings import settings
from app.updates import (
    _iter_releases,
    find_release,
    is_newer,
    latest_for,
    normalize_platform,
    parse_version,
    releases_dir,
)

#: File types a platform's build may come as.
EXTENSIONS: dict[str, tuple[str, ...]] = {
    "windows": ("zip", "exe", "msix"),
    "linux": ("tar.gz", "appimage", "deb"),
    "android": ("apk",),
    "macos": ("dmg", "zip"),
}

_VERSION = re.compile(r"^\d+\.\d+\.\d+$")

log = logging.getLogger(__name__)

#: Replaced in tests to answer instead of GitHub.
github_transport: httpx.AsyncBaseTransport | None = None

#: Replaced in tests to answer instead of the file host behind a download URL.
download_transport: httpx.AsyncBaseTransport | None = None

#: Content types worth mapping to an extension when the URL hides the name.
_CONTENT_TYPES = {
    "application/zip": "zip",
    "application/x-zip-compressed": "zip",
    "application/vnd.android.package-archive": "apk",
    "application/gzip": "tar.gz",
    "application/x-gzip": "tar.gz",
    "application/x-tar": "tar.gz",
    "application/x-msdownload": "exe",
    "application/vnd.microsoft.portable-executable": "exe",
    "application/x-msi": "msix",
    "application/x-debian-package": "deb",
    "application/vnd.debian.binary-package": "deb",
    "application/x-apple-diskimage": "dmg",
}


class ReleaseError(Exception):
    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def release_name(version: str, platform: str, extension: str) -> str:
    """The file name the update server recognises, or a ReleaseError."""
    version = (version or "").strip().lstrip("v")
    if not _VERSION.match(version):
        raise ReleaseError("Give the version as three numbers, e.g. 1.5.0.")
    canonical = normalize_platform(platform)
    if canonical not in EXTENSIONS:
        raise ReleaseError("Choose Windows, Linux, Android or macOS.")
    ext = (extension or "").strip().lower().lstrip(".")
    if ext not in EXTENSIONS[canonical]:
        allowed = ", ".join(f".{e}" for e in EXTENSIONS[canonical])
        raise ReleaseError(f"A {canonical} build must be {allowed}.")
    # The pattern in app/updates.py wants the AppImage extension spelt so.
    ext = "AppImage" if ext == "appimage" else ext
    return f"rssms-{version}-{canonical}.{ext}"


@dataclass
class DownloadJob:
    """One server-side download, polled by the panel while it runs."""

    id: str
    version: str
    platform: str
    state: str = "downloading"
    filename: str | None = None
    downloaded: int = 0
    total: int | None = None
    error: str | None = None
    result: dict[str, Any] | None = None

    def to_json(self) -> dict[str, Any]:
        return {
            "jobId": self.id,
            "state": self.state,
            "version": self.version,
            "platform": self.platform,
            "filename": self.filename,
            "downloaded": self.downloaded,
            "total": self.total,
            "error": self.error,
            "release": self.result,
        }


#: Recent downloads, kept so the panel can poll after the start call returns.
_download_jobs: "OrderedDict[str, DownloadJob]" = OrderedDict()
_MAX_DOWNLOAD_JOBS = 25

#: Strong references to running downloads, so they are never garbage collected.
_download_tasks: "set[asyncio.Task[None]]" = set()


def find_download_job(job_id: str) -> DownloadJob | None:
    return _download_jobs.get(job_id)


def start_download(
    url: str,
    version: str,
    platform: str,
    *,
    expected_sha256: str | None = None,
) -> DownloadJob:
    """Fetches a build from [url] in the background and publishes it.

    The panel gets a job id immediately and polls :func:`find_download_job`,
    so a 300 MB build never streams through the operator's browser.
    """
    parsed = urlparse((url or "").strip())
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ReleaseError("Give an http(s) link to the build file.")
    version = (version or "").strip().lstrip("v")
    if not _VERSION.match(version):
        raise ReleaseError("Give the version as three numbers, e.g. 1.6.0.")
    canonical = normalize_platform(platform)
    if canonical not in EXTENSIONS:
        raise ReleaseError("Choose Windows, Linux, Android or macOS.")

    job = DownloadJob(
        id=uuid.uuid4().hex,
        version=version,
        platform=canonical,
    )
    _download_jobs[job.id] = job
    while len(_download_jobs) > _MAX_DOWNLOAD_JOBS:
        _download_jobs.popitem(last=False)
    task = asyncio.create_task(_download_release(job, parsed.geturl(), expected_sha256))
    _download_tasks.add(task)
    task.add_done_callback(_download_tasks.discard)
    return job


async def _download_release(
    job: DownloadJob,
    url: str,
    expected_sha256: str | None,
) -> None:
    try:
        async with httpx.AsyncClient(
            timeout=httpx.Timeout(30.0, read=600.0),
            follow_redirects=True,
            transport=download_transport,
        ) as client:
            async with client.stream("GET", url) as response:
                if response.status_code == 404:
                    raise ReleaseError("The link answered 404: the file is gone.", 404)
                if response.status_code >= 400:
                    raise ReleaseError(
                        f"The download link answered {response.status_code}.", 502
                    )
                length = response.headers.get("content-length", "")
                if length.isdigit():
                    job.total = int(length)
                    if job.total > settings.release_max_bytes:
                        limit = settings.release_max_bytes // (1024 * 1024)
                        raise ReleaseError(
                            f"The file is larger than {limit} MB.", 413
                        )

                filename = _download_filename(url, response)
                extension = extension_of(filename)
                if extension not in EXTENSIONS[job.platform]:
                    extension = (
                        _CONTENT_TYPES.get(
                            response.headers.get("content-type", "")
                            .split(";", 1)[0]
                            .strip()
                            .lower(),
                            "",
                        )
                        or extension
                    )
                name = release_name(job.version, job.platform, extension)
                job.filename = name

                async def chunks() -> AsyncIterator[bytes]:
                    async for chunk in response.aiter_bytes():
                        job.downloaded += len(chunk)
                        yield chunk

                job.result = await save_stream(
                    name, chunks(), expected_sha256=expected_sha256
                )
                job.filename = str(job.result["filename"])
                job.downloaded = int(job.result["size"])
                job.total = job.downloaded
                job.state = "done"
    except ReleaseError as exc:
        job.state = "error"
        job.error = exc.message
    except httpx.HTTPError as exc:
        job.state = "error"
        job.error = f"Could not download the file: {exc}"
    except Exception:
        log.exception("Release download failed")
        job.state = "error"
        job.error = "The download failed on the server."


def _download_filename(url: str, response: httpx.Response) -> str:
    """The name the host gave the file, or the last part of the URL."""
    disposition = response.headers.get("content-disposition", "")
    match = re.search(r"filename\*=UTF-8''([^;]+)", disposition, re.IGNORECASE)
    if match:
        return unquote(match.group(1).strip().strip('"'))
    match = re.search(r'filename="?([^";]+)"?', disposition, re.IGNORECASE)
    if match:
        return unquote(match.group(1).strip())
    return Path(unquote(urlparse(url).path)).name or "build"


def extension_of(filename: str) -> str:
    lower = (filename or "").lower()
    if lower.endswith(".tar.gz"):
        return "tar.gz"
    return lower.rsplit(".", 1)[-1] if "." in lower else ""


def list_releases() -> list[dict[str, Any]]:
    latest = {}
    for platform in EXTENSIONS:
        release = latest_for(platform)
        if release is not None:
            latest[platform] = release.filename
    rows = []
    for release in sorted(
        _iter_releases(), key=lambda r: (r.platform, r.version_parts), reverse=True
    ):
        rows.append(
            {
                "filename": release.filename,
                "version": release.version,
                "platform": release.platform,
                "size": release.size,
                "sha256": release.sha256(),
                "publishedAt": release.published_at,
                "offered": latest.get(release.platform) == release.filename,
            }
        )
    return rows


async def save_stream(
    filename: str,
    chunks: AsyncIterator[bytes],
    *,
    expected_sha256: str | None = None,
) -> dict[str, Any]:
    """Writes an upload to the releases folder without holding it in memory."""
    directory = releases_dir()
    directory.mkdir(parents=True, exist_ok=True)
    limit = settings.release_max_bytes
    digest = hashlib.sha256()
    size = 0
    fd, temp_name = tempfile.mkstemp(prefix=".upload-", dir=directory)
    temp = Path(temp_name)
    try:
        with os.fdopen(fd, "wb") as out:
            async for chunk in chunks:
                if not chunk:
                    continue
                size += len(chunk)
                if size > limit:
                    raise ReleaseError(
                        f"The file is larger than {limit // (1024 * 1024)} MB.", 413
                    )
                digest.update(chunk)
                out.write(chunk)
        if size == 0:
            raise ReleaseError("The upload was empty.")
        actual = digest.hexdigest()
        if expected_sha256 and expected_sha256.strip().lower() != actual:
            raise ReleaseError("The file arrived damaged (checksum mismatch).")
        os.replace(temp, directory / filename)
        # mkstemp makes the file owner-only; a published build is public.
        os.chmod(directory / filename, 0o644)
    except BaseException:
        temp.unlink(missing_ok=True)
        raise
    release = find_release(filename)
    return {
        "filename": filename,
        "size": size,
        "sha256": actual,
        "version": release.version if release else None,
        "platform": release.platform if release else None,
    }


def delete_release(filename: str) -> None:
    release = find_release(filename)
    if release is None:
        raise ReleaseError("That build was not found.", 404)
    release.path.unlink()


async def import_github_release(tag: str) -> dict[str, Any]:
    """Copies a GitHub release's update-ready builds into the releases folder.

    Takes the assets named ``rssms-<version>-<platform>.<ext>`` (the CI
    attaches them to every tagged release). Needs GITHUB_RELEASES_REPO, and
    GITHUB_TOKEN when the repository is private.
    """
    repo = (settings.github_releases_repo or "").strip()
    if not repo:
        raise ReleaseError(
            "Importing from GitHub is not set up: set GITHUB_RELEASES_REPO "
            "(owner/name) and, for a private repository, GITHUB_TOKEN.",
            503,
        )
    tag = (tag or "").strip()
    if not tag:
        raise ReleaseError("Give the release tag, e.g. v1.5.0.")
    if not tag.startswith("v") and parse_version(tag):
        tag = f"v{tag}"
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if settings.github_token:
        headers["Authorization"] = f"Bearer {settings.github_token}"

    async with httpx.AsyncClient(
        timeout=60, follow_redirects=True, transport=github_transport
    ) as client:
        found = await client.get(
            f"https://api.github.com/repos/{repo}/releases/tags/{tag}", headers=headers
        )
        if found.status_code == 404:
            raise ReleaseError(
                f"No release {tag} in {repo} (or the token cannot read it).", 404
            )
        if found.status_code >= 400:
            raise ReleaseError(f"GitHub refused: {found.status_code}.", 502)
        assets = [
            asset
            for asset in found.json().get("assets", [])
            if find_name_ok(asset.get("name", ""))
        ]
        if not assets:
            raise ReleaseError(
                f"{tag} has no update-ready builds (files named rssms-<version>-"
                "<platform>.<ext>). Was it built by the current CI?",
                404,
            )
        imported = []
        for asset in assets:
            name = asset["name"]
            download_headers = dict(headers, Accept="application/octet-stream")
            async with client.stream(
                "GET", asset["url"], headers=download_headers
            ) as response:
                if response.status_code >= 400:
                    raise ReleaseError(
                        f"Could not download {name} ({response.status_code}).", 502
                    )
                imported.append(await save_stream(name, response.aiter_bytes()))
    return {"tag": tag, "imported": imported}


def find_name_ok(name: str) -> bool:
    """Whether a GitHub asset is a build this server can offer."""
    from app.updates import _RELEASE_RE

    match = _RELEASE_RE.match(name or "")
    return bool(match) and normalize_platform(match.group("platform")) in EXTENSIONS


def offered_version(platform: str) -> str | None:
    release = latest_for(platform)
    return release.version if release else None


__all__ = [
    "EXTENSIONS",
    "DownloadJob",
    "ReleaseError",
    "delete_release",
    "extension_of",
    "find_download_job",
    "import_github_release",
    "is_newer",
    "list_releases",
    "offered_version",
    "release_name",
    "save_stream",
    "start_download",
]
