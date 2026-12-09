"""Operator-editable settings, stored in the database.

Everything here overlays the environment-based [settings]. A value set from
the admin panel (for example the school's SMTP account) is written to the
``app_settings`` table and read back in preference to the matching environment
variable, so credentials can be changed without a redeploy. A key that has
never been set falls through to the environment default.

Reads are cached for a few seconds so a busy endpoint does not query the
database on every call; a write clears the cache immediately.
"""

from __future__ import annotations

import threading
import time
from dataclasses import dataclass
from typing import Any

from .. import db
from ..settings import settings

# The settings the panel may edit, grouped so the API can expose them as a set.
SMTP_KEYS: tuple[str, ...] = (
    "smtp_host",
    "smtp_port",
    "smtp_username",
    "smtp_password",
    "smtp_from",
    "smtp_starttls",
    "smtp_timeout_seconds",
)

_CACHE_TTL_SECONDS = 5.0
_lock = threading.Lock()
_cache: dict[str, str] | None = None
_cache_at = 0.0


def _load() -> dict[str, str]:
    global _cache, _cache_at
    now = time.monotonic()
    with _lock:
        if _cache is not None and (now - _cache_at) < _CACHE_TTL_SECONDS:
            return dict(_cache)
    if not db.enabled():
        return {}
    try:
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT name, value FROM app_settings")
                rows = {row["name"]: row["value"] for row in cur.fetchall()}
    except Exception:  # noqa: BLE001 - never let a config read break a request
        return dict(_cache) if _cache is not None else {}
    with _lock:
        _cache = rows
        _cache_at = time.monotonic()
    return dict(rows)


def invalidate() -> None:
    global _cache, _cache_at
    with _lock:
        _cache = None
        _cache_at = 0.0


def get(name: str, default: str | None = None) -> str | None:
    """A stored override for [name], or [default]."""
    value = _load().get(name)
    return value if value is not None else default


def set_many(values: dict[str, Any]) -> None:
    """Upsert each key; a value of None deletes the override (falls back to env)."""
    if not values:
        return
    now = db.now_utc()
    with db.transaction() as conn:
        with conn.cursor() as cur:
            for name, value in values.items():
                if value is None:
                    cur.execute("DELETE FROM app_settings WHERE name=%s", (name,))
                    continue
                cur.execute(
                    "INSERT INTO app_settings (name, value, updated_at) "
                    "VALUES (%s, %s, %s) "
                    "ON DUPLICATE KEY UPDATE value=VALUES(value), "
                    "updated_at=VALUES(updated_at)",
                    (name, str(value), now),
                )
    invalidate()


def _as_bool(value: str | None, default: bool) -> bool:
    if value is None:
        return default
    return value.strip().lower() in ("1", "true", "yes", "on")


def _as_int(value: str | None, default: int) -> int:
    if value is None:
        return default
    try:
        return int(str(value).strip())
    except (TypeError, ValueError):
        return default


@dataclass(slots=True)
class SmtpConfig:
    host: str
    port: int
    username: str
    password: str
    sender: str
    starttls: bool
    timeout_seconds: int

    @property
    def configured(self) -> bool:
        return bool(self.host and self.sender)


def effective_smtp() -> SmtpConfig:
    """SMTP settings with database overrides layered over the environment."""
    stored = _load()

    def pick(key: str, env_value: str) -> str:
        value = stored.get(key)
        return value if value is not None else env_value

    return SmtpConfig(
        host=pick("smtp_host", settings.smtp_host),
        port=_as_int(stored.get("smtp_port"), settings.smtp_port),
        username=pick("smtp_username", settings.smtp_username),
        password=pick("smtp_password", settings.smtp_password),
        sender=pick("smtp_from", settings.smtp_from),
        starttls=_as_bool(stored.get("smtp_starttls"), settings.smtp_starttls),
        timeout_seconds=_as_int(
            stored.get("smtp_timeout_seconds"), settings.smtp_timeout_seconds
        ),
    )
