from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

from app.settings import settings

# Releases are plain files dropped into the releases directory, named
#   rssms-<version>-<platform>.<extension>
# for example `rssms-1.1.0-windows.exe` or `rssms-1.1.0-linux.AppImage`.
# The server never rewrites them; publishing a new build is a file copy.
_RELEASE_RE = re.compile(
    r"^rssms-(?P<version>\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)"
    r"-(?P<platform>[A-Za-z0-9]+)\.(?P<ext>[A-Za-z0-9.]+)$"
)

# Anything a client might call its platform, mapped to one canonical name.
_PLATFORM_ALIASES = {
    "windows": "windows",
    "win": "windows",
    "win32": "windows",
    "win64": "windows",
    "exe": "windows",
    "linux": "linux",
    "appimage": "linux",
    "deb": "linux",
    "macos": "macos",
    "mac": "macos",
    "osx": "macos",
    "darwin": "macos",
    "dmg": "macos",
    "android": "android",
    "apk": "android",
    "ios": "ios",
}

_BACKEND_ROOT = Path(__file__).resolve().parent.parent

# sha256 digests are expensive, so cache them against the file's identity.
_sha_cache: dict[tuple[str, int, int], str] = {}


@dataclass(frozen=True)
class Release:
    version: str
    version_parts: tuple[int, int, int]
    platform: str
    path: Path

    @property
    def filename(self) -> str:
        return self.path.name

    @property
    def size(self) -> int:
        return self.path.stat().st_size

    @property
    def published_at(self) -> str:
        return datetime.fromtimestamp(
            self.path.stat().st_mtime, tz=timezone.utc
        ).isoformat()

    def sha256(self) -> str:
        stat = self.path.stat()
        key = (str(self.path), stat.st_size, int(stat.st_mtime))
        cached = _sha_cache.get(key)
        if cached is not None:
            return cached
        digest = hashlib.sha256(self.path.read_bytes()).hexdigest()
        _sha_cache[key] = digest
        return digest


def releases_dir() -> Path:
    """Absolute path of the releases directory, resolved from settings."""
    configured = Path(settings.releases_dir)
    return configured if configured.is_absolute() else _BACKEND_ROOT / configured


def normalize_platform(name: str | None) -> str:
    if not name:
        return "unknown"
    return _PLATFORM_ALIASES.get(name.strip().lower(), name.strip().lower())


def parse_version(version: str | None) -> tuple[int, int, int] | None:
    """Parse the leading `x.y.z` of a version, ignoring any pre-release tag."""
    if not version:
        return None
    match = re.match(r"^(\d+)\.(\d+)\.(\d+)", version.strip())
    if match is None:
        return None
    return int(match.group(1)), int(match.group(2)), int(match.group(3))


def is_newer(latest: str | None, current: str | None) -> bool:
    """True when [latest] is a strictly newer version than [current].

    An unparseable [current] (a hand-edited build, say) counts as older so the
    school is always offered a real release rather than silently told it is
    current.
    """
    latest_parts = parse_version(latest)
    if latest_parts is None:
        return False
    current_parts = parse_version(current)
    if current_parts is None:
        return True
    return latest_parts > current_parts


def _iter_releases() -> list[Release]:
    directory = releases_dir()
    if not directory.is_dir():
        return []

    found: list[Release] = []
    for entry in directory.iterdir():
        if not entry.is_file():
            continue
        match = _RELEASE_RE.match(entry.name)
        if match is None:
            continue
        parts = parse_version(match.group("version"))
        if parts is None:
            continue
        found.append(
            Release(
                version=match.group("version"),
                version_parts=parts,
                platform=normalize_platform(match.group("platform")),
                path=entry,
            )
        )
    return found


def latest_for(platform: str) -> Release | None:
    """The highest-versioned release published for [platform], if any."""
    wanted = normalize_platform(platform)
    candidates = [r for r in _iter_releases() if r.platform == wanted]
    if not candidates:
        return None
    return max(candidates, key=lambda r: r.version_parts)


def find_release(filename: str) -> Release | None:
    """Locate one release by file name, refusing anything outside the folder.

    Guards the download endpoint against `../` path traversal.
    """
    if not filename or Path(filename).name != filename:
        return None
    for release in _iter_releases():
        if release.filename == filename:
            return release
    return None
