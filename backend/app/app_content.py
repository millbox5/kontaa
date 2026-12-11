"""What the admin panel shows inside the app: the dashboard illustration and
announcements.

* **Illustration** — one image (PNG, JPEG, WebP, GIF or SVG) shown in the
  dashboard's header card. The file is stored under ``CONTENT_DIR`` with a
  version (its SHA-256 prefix), so the app caches it forever and re-downloads
  only when the version changes.
* **Feedback requests** — see ``app.feedback``: a popup asking a question
  (rating, choice, yes/no or free text), with the answers collected here.
* **Announcements** — a banner at the top of the app. Each one carries a text
  per language (``translations``: language code -> title and body); the app
  shows the language matching the computer and falls back to the
  announcement's ``defaultLanguage``. It can be aimed at one school, scheduled,
  paused, styled (info / update / warning / success) and made dismissible.

Stored in a small SQLite file next to the image rather than in MySQL, so the
content (and the rest of the service) works while the cloud database is down.
"""

from __future__ import annotations

import hashlib
import json
import re
import secrets
import sqlite3
import threading
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterator

from app.settings import settings

_BACKEND_ROOT = Path(__file__).resolve().parents[1]
_LOCK = threading.Lock()

KINDS = ("info", "update", "warning", "success")
#: Image types the app can draw (SVG through flutter_svg).
IMAGE_TYPES = {
    "image/png": "png",
    "image/jpeg": "jpg",
    "image/webp": "webp",
    "image/gif": "gif",
    "image/svg+xml": "svg",
}
_MAGIC = (
    (b"\x89PNG\r\n\x1a\n", "png"),
    (b"\xff\xd8\xff", "jpg"),
    (b"GIF87a", "gif"),
    (b"GIF89a", "gif"),
)
_LANG = re.compile(r"^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$")
_SAFE_URL = re.compile(r"^https?://[^\s<>\"']{1,500}$")
MAX_LANGUAGES = 12

_SCHEMA = (
    """
    CREATE TABLE IF NOT EXISTS illustration (
        id         INTEGER PRIMARY KEY CHECK (id = 1),
        version    TEXT NOT NULL,
        ext        TEXT NOT NULL,
        size       INTEGER NOT NULL,
        alt        TEXT NOT NULL DEFAULT '',
        enabled    INTEGER NOT NULL DEFAULT 1,
        updated_at TEXT NOT NULL,
        updated_by TEXT NOT NULL DEFAULT ''
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS announcements (
        id               TEXT PRIMARY KEY,
        kind             TEXT NOT NULL DEFAULT 'info',
        translations     TEXT NOT NULL,
        default_language TEXT NOT NULL,
        school_code      TEXT NOT NULL DEFAULT '',
        link_url         TEXT NOT NULL DEFAULT '',
        link_label       TEXT NOT NULL DEFAULT '',
        dismissible      INTEGER NOT NULL DEFAULT 1,
        active           INTEGER NOT NULL DEFAULT 1,
        starts_at        TEXT,
        ends_at          TEXT,
        created_at       TEXT NOT NULL,
        updated_at       TEXT NOT NULL,
        created_by       TEXT NOT NULL DEFAULT ''
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS surveys (
        id               TEXT PRIMARY KEY,
        kind             TEXT NOT NULL,
        translations     TEXT NOT NULL,
        default_language TEXT NOT NULL,
        school_code      TEXT NOT NULL DEFAULT '',
        allow_comment    INTEGER NOT NULL DEFAULT 1,
        active           INTEGER NOT NULL DEFAULT 1,
        round            INTEGER NOT NULL DEFAULT 1,
        starts_at        TEXT,
        ends_at          TEXT,
        created_at       TEXT NOT NULL,
        updated_at       TEXT NOT NULL,
        created_by       TEXT NOT NULL DEFAULT ''
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS survey_responses (
        id          TEXT PRIMARY KEY,
        survey_id   TEXT NOT NULL,
        round       INTEGER NOT NULL,
        school_code TEXT NOT NULL DEFAULT '',
        install_id  TEXT NOT NULL DEFAULT '',
        user_id     TEXT NOT NULL DEFAULT '',
        user_name   TEXT NOT NULL DEFAULT '',
        user_email  TEXT NOT NULL DEFAULT '',
        language    TEXT NOT NULL DEFAULT '',
        app_version TEXT NOT NULL DEFAULT '',
        value       INTEGER,
        comment     TEXT NOT NULL DEFAULT '',
        created_at  TEXT NOT NULL,
        UNIQUE (survey_id, round, install_id, user_id)
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_survey_responses ON survey_responses (survey_id, round)",
    """
    CREATE TABLE IF NOT EXISTS feedback_messages (
        id          TEXT PRIMARY KEY,
        school_code TEXT NOT NULL DEFAULT '',
        install_id  TEXT NOT NULL DEFAULT '',
        user_id     TEXT NOT NULL DEFAULT '',
        user_name   TEXT NOT NULL DEFAULT '',
        user_email  TEXT NOT NULL DEFAULT '',
        app_version TEXT NOT NULL DEFAULT '',
        message     TEXT NOT NULL,
        created_at  TEXT NOT NULL
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_feedback_messages ON feedback_messages (created_at)",
)


class ContentError(Exception):
    def __init__(self, status_code: int, message: str) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.message = message


# --------------------------------------------------------------------------- #
# Plumbing
# --------------------------------------------------------------------------- #


def content_dir() -> Path:
    configured = Path(settings.content_dir)
    path = configured if configured.is_absolute() else _BACKEND_ROOT / configured
    path.mkdir(parents=True, exist_ok=True)
    return path


_ready: set[str] = set()


@contextmanager
def _db() -> Iterator[sqlite3.Connection]:
    path = str(content_dir() / "content.db")
    with _LOCK:
        conn = sqlite3.connect(path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            if path not in _ready:
                conn.execute("PRAGMA journal_mode=WAL")
                for statement in _SCHEMA:
                    conn.execute(statement)
                survey_columns = {
                    row["name"] for row in conn.execute("PRAGMA table_info(surveys)")
                }
                if "target_user_id" not in survey_columns:
                    conn.execute(
                        "ALTER TABLE surveys ADD COLUMN target_user_id TEXT NOT NULL DEFAULT ''"
                    )
                _ready.add(path)
            yield conn
            conn.commit()
        finally:
            conn.close()


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(moment: datetime) -> str:
    return moment.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def _parse_moment(value: Any, field: str) -> str | None:
    if value in (None, ""):
        return None
    try:
        moment = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError as exc:
        raise ContentError(400, f"{field} is not a date and time.") from exc
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return _iso(moment)


def _clip(value: Any, limit: int) -> str:
    return str(value if value is not None else "").replace("\x00", "").strip()[:limit]


# --------------------------------------------------------------------------- #
# Illustration
# --------------------------------------------------------------------------- #


def _sniff(data: bytes, declared: str) -> str:
    """The file's real type; refuses anything that is not an image we draw."""
    for magic, ext in _MAGIC:
        if data.startswith(magic):
            return ext
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    head = data[:1024].lstrip().lower()
    if declared == "image/svg+xml" or head.startswith(b"<?xml") or head.startswith(b"<svg"):
        if b"<svg" not in data[:4096].lower():
            raise ContentError(400, "That SVG file has no <svg> element.")
        lowered = data.lower()
        # The app draws SVG natively, but keep script-bearing files out anyway.
        if b"<script" in lowered or b"javascript:" in lowered or b"<foreignobject" in lowered:
            raise ContentError(400, "SVG files with scripts or embedded HTML are not accepted.")
        return "svg"
    raise ContentError(415, "Upload a PNG, JPEG, WebP, GIF or SVG image.")


def _illustration_json(row: sqlite3.Row | None) -> dict[str, Any] | None:
    if row is None:
        return None
    return {
        "version": row["version"],
        "format": row["ext"],
        "size": row["size"],
        "alt": row["alt"],
        "enabled": bool(row["enabled"]),
        "updatedAt": row["updated_at"],
        "updatedBy": row["updated_by"],
        "path": f"/api/v1/app/illustration?v={row['version']}",
    }


def get_illustration() -> dict[str, Any] | None:
    with _db() as conn:
        row = conn.execute("SELECT * FROM illustration WHERE id = 1").fetchone()
    return _illustration_json(row)


def save_illustration(data: bytes, content_type: str, *, alt: str = "", actor: str = "") -> dict[str, Any]:
    if not data:
        raise ContentError(400, "The image is empty.")
    if len(data) > settings.content_image_max_bytes:
        raise ContentError(413, "That image is too large.")
    ext = _sniff(data, (content_type or "").split(";")[0].strip().lower())
    version = hashlib.sha256(data).hexdigest()[:16]
    folder = content_dir()
    target = folder / f"illustration-{version}.{ext}"
    temp = folder / f".upload-{secrets.token_hex(4)}"
    temp.write_bytes(data)
    temp.replace(target)
    with _db() as conn:
        previous = conn.execute("SELECT version, ext, alt FROM illustration WHERE id = 1").fetchone()
        conn.execute(
            "INSERT INTO illustration (id, version, ext, size, alt, enabled, updated_at, updated_by) "
            "VALUES (1, ?, ?, ?, ?, 1, ?, ?) ON CONFLICT(id) DO UPDATE SET version = excluded.version, "
            "ext = excluded.ext, size = excluded.size, alt = excluded.alt, enabled = 1, "
            "updated_at = excluded.updated_at, updated_by = excluded.updated_by",
            (
                version,
                ext,
                len(data),
                _clip(alt, 200) or (previous["alt"] if previous else ""),
                _iso(_now()),
                _clip(actor, 191),
            ),
        )
        row = conn.execute("SELECT * FROM illustration WHERE id = 1").fetchone()
    if previous and (previous["version"], previous["ext"]) != (version, ext):
        (folder / f"illustration-{previous['version']}.{previous['ext']}").unlink(missing_ok=True)
    return _illustration_json(row)  # type: ignore[return-value]


def update_illustration(*, alt: str | None = None, enabled: bool | None = None, actor: str = "") -> dict[str, Any]:
    with _db() as conn:
        row = conn.execute("SELECT * FROM illustration WHERE id = 1").fetchone()
        if row is None:
            raise ContentError(404, "No illustration has been uploaded yet.")
        conn.execute(
            "UPDATE illustration SET alt = ?, enabled = ?, updated_at = ?, updated_by = ? WHERE id = 1",
            (
                _clip(alt, 200) if alt is not None else row["alt"],
                int(enabled) if enabled is not None else row["enabled"],
                _iso(_now()),
                _clip(actor, 191),
            ),
        )
        row = conn.execute("SELECT * FROM illustration WHERE id = 1").fetchone()
    return _illustration_json(row)  # type: ignore[return-value]


def delete_illustration() -> None:
    with _db() as conn:
        row = conn.execute("SELECT version, ext FROM illustration WHERE id = 1").fetchone()
        conn.execute("DELETE FROM illustration WHERE id = 1")
    if row:
        (content_dir() / f"illustration-{row['version']}.{row['ext']}").unlink(missing_ok=True)


def illustration_file() -> tuple[Path, str] | None:
    """The current image and its media type, or None."""
    current = get_illustration()
    if current is None:
        return None
    path = content_dir() / f"illustration-{current['version']}.{current['format']}"
    if not path.is_file():
        return None
    media = next(t for t, e in IMAGE_TYPES.items() if e == current["format"])
    return path, media


# --------------------------------------------------------------------------- #
# Announcements
# --------------------------------------------------------------------------- #


def _clean_translations(raw: Any) -> dict[str, dict[str, str]]:
    if not isinstance(raw, dict) or not raw:
        raise ContentError(400, "Write the announcement in at least one language.")
    if len(raw) > MAX_LANGUAGES:
        raise ContentError(400, f"Up to {MAX_LANGUAGES} languages per announcement.")
    clean: dict[str, dict[str, str]] = {}
    for code, text in raw.items():
        lang = str(code).strip()
        if not _LANG.match(lang):
            raise ContentError(400, f"“{lang}” is not a language code such as en, rw, fr or sw.")
        text = text if isinstance(text, dict) else {}
        title = _clip(text.get("title"), 120)
        body = _clip(text.get("body"), 600)
        if not title and not body:
            continue
        clean[lang.lower()] = {"title": title, "body": body}
    if not clean:
        raise ContentError(400, "Write the announcement in at least one language.")
    return clean


def _announcement_json(row: sqlite3.Row) -> dict[str, Any]:
    now = _now()
    starts = row["starts_at"]
    ends = row["ends_at"]
    if not row["active"]:
        state = "paused"
    elif ends and datetime.fromisoformat(ends.replace("Z", "+00:00")) <= now:
        state = "ended"
    elif starts and datetime.fromisoformat(starts.replace("Z", "+00:00")) > now:
        state = "scheduled"
    else:
        state = "live"
    return {
        "id": row["id"],
        "kind": row["kind"],
        "translations": json.loads(row["translations"]),
        "defaultLanguage": row["default_language"],
        "schoolCode": row["school_code"],
        "linkUrl": row["link_url"],
        "linkLabel": row["link_label"],
        "dismissible": bool(row["dismissible"]),
        "active": bool(row["active"]),
        "startsAt": starts,
        "endsAt": ends,
        "createdAt": row["created_at"],
        "updatedAt": row["updated_at"],
        "createdBy": row["created_by"],
        "state": state,
    }


def _values(body: dict[str, Any]) -> dict[str, Any]:
    translations = _clean_translations(body.get("translations"))
    default = str(body.get("defaultLanguage") or "").strip().lower()
    if default not in translations:
        default = next(iter(translations))
    kind = str(body.get("kind") or "info")
    if kind not in KINDS:
        raise ContentError(400, "The style must be info, update, warning or success.")
    link = _clip(body.get("linkUrl"), 500)
    if link and not _SAFE_URL.match(link):
        raise ContentError(400, "The link must start with http:// or https://.")
    starts = _parse_moment(body.get("startsAt"), "The start")
    ends = _parse_moment(body.get("endsAt"), "The end")
    if starts and ends and ends <= starts:
        raise ContentError(400, "The end must be after the start.")
    return {
        "kind": kind,
        "translations": json.dumps(translations, ensure_ascii=False),
        "default_language": default,
        "school_code": _clip(body.get("schoolCode"), 64),
        "link_url": link,
        "link_label": _clip(body.get("linkLabel"), 40) if link else "",
        "dismissible": int(body.get("dismissible", True) is not False),
        "active": int(body.get("active", True) is not False),
        "starts_at": starts,
        "ends_at": ends,
    }


def create_announcement(body: dict[str, Any], actor: str = "") -> dict[str, Any]:
    values = _values(body)
    stamp = _iso(_now())
    announcement_id = secrets.token_hex(8)
    with _db() as conn:
        conn.execute(
            "INSERT INTO announcements (id, kind, translations, default_language, school_code, "
            "link_url, link_label, dismissible, active, starts_at, ends_at, created_at, updated_at, "
            "created_by) VALUES (:id, :kind, :translations, :default_language, :school_code, "
            ":link_url, :link_label, :dismissible, :active, :starts_at, :ends_at, :stamp, :stamp, :actor)",
            {**values, "id": announcement_id, "stamp": stamp, "actor": _clip(actor, 191)},
        )
        row = conn.execute("SELECT * FROM announcements WHERE id = ?", (announcement_id,)).fetchone()
    return _announcement_json(row)


def update_announcement(announcement_id: str, body: dict[str, Any]) -> dict[str, Any]:
    with _db() as conn:
        row = conn.execute("SELECT * FROM announcements WHERE id = ?", (announcement_id,)).fetchone()
        if row is None:
            raise ContentError(404, "That announcement does not exist.")
        current = _announcement_json(row)
        merged = {**current, **body}
        values = _values(merged)
        conn.execute(
            "UPDATE announcements SET kind = :kind, translations = :translations, "
            "default_language = :default_language, school_code = :school_code, link_url = :link_url, "
            "link_label = :link_label, dismissible = :dismissible, active = :active, "
            "starts_at = :starts_at, ends_at = :ends_at, updated_at = :stamp WHERE id = :id",
            {**values, "id": announcement_id, "stamp": _iso(_now())},
        )
        row = conn.execute("SELECT * FROM announcements WHERE id = ?", (announcement_id,)).fetchone()
    return _announcement_json(row)


def delete_announcement(announcement_id: str) -> None:
    with _db() as conn:
        deleted = conn.execute("DELETE FROM announcements WHERE id = ?", (announcement_id,)).rowcount
    if not deleted:
        raise ContentError(404, "That announcement does not exist.")


def list_announcements() -> list[dict[str, Any]]:
    with _db() as conn:
        rows = conn.execute("SELECT * FROM announcements ORDER BY created_at DESC LIMIT 200").fetchall()
    return [_announcement_json(row) for row in rows]


def live_announcements(school_code: str = "") -> list[dict[str, Any]]:
    """What one installation should show now, newest first."""
    school = school_code.strip().lower()
    out = []
    for item in list_announcements():
        if item["state"] != "live":
            continue
        target = item["schoolCode"].strip().lower()
        if target and target != school:
            continue
        out.append(
            {
                key: item[key]
                for key in (
                    "id",
                    "kind",
                    "translations",
                    "defaultLanguage",
                    "linkUrl",
                    "linkLabel",
                    "dismissible",
                    "startsAt",
                    "endsAt",
                    "updatedAt",
                )
            }
        )
    return out
