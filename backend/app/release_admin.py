"""Publishing app builds for auto-update, from the admin panel.

Builds are plain files in the releases folder named
``rssms-<version>-<platform>.<ext>`` (see app/updates.py). Installed apps ask
``/api/v1/app/update`` and update themselves to the highest version for their
platform, so publishing is: put a correctly named file in the folder.

Three ways in, all writing atomically (temporary file, then rename):

* an upload streamed from the admin panel;
* an import from a GitHub release (the CI already attaches files named for
  this folder), server to server, so nothing large goes through a browser;
* deleting a build takes it out of the update offer.
"""

from __future__ import annotations

import hashlib
import os
import re
import tempfile
from pathlib import Path
from typing import Any, AsyncIterator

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

#: Replaced in tests to answer instead of GitHub.
github_transport: httpx.AsyncBaseTransport | None = None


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
    "ReleaseError",
    "delete_release",
    "extension_of",
    "import_github_release",
    "is_newer",
    "list_releases",
    "offered_version",
    "release_name",
    "save_stream",
]
