"""Storage for the IT rollout CLI: links, runs, their events and snapshots.

A small SQLite file under ``FLEET_DIR`` rather than MySQL: the rollout must keep
reporting even when the cloud database is the thing being repaired, and every
row here is operational history, not school data.

* A **link** is what the admin panel hands to a school's IT person. Its code is
  part of the pasted command; it can be scoped to one school, expires, and can
  be revoked.
* A **run** is one machine executing the script. It authenticates its later
  calls with a random token returned when it registers (stored hashed).
* An **event** is one line of a run's log, shown live in the panel.
"""

from __future__ import annotations

import hashlib
import json
import secrets
import sqlite3
import threading
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterator

from app.settings import settings

_BACKEND_ROOT = Path(__file__).resolve().parents[2]
_LOCK = threading.Lock()

# No 0/O/1/I/L: the code may be read out over the phone.
_CODE_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"
CODE_LENGTH = 10

RUN_STATUSES = ("running", "succeeded", "warning", "failed")
EVENT_LEVELS = ("info", "ok", "warn", "error")

#: A running run silent for this long is shown as having lost contact.
STALE_AFTER = timedelta(minutes=10)

_SCHEMA = (
    """
    CREATE TABLE IF NOT EXISTS agent_heartbeats (
        machine_id  TEXT PRIMARY KEY,
        code        TEXT NOT NULL DEFAULT '',
        hostname    TEXT NOT NULL DEFAULT '',
        platform    TEXT NOT NULL DEFAULT '',
        version     TEXT NOT NULL DEFAULT '',
        status      TEXT NOT NULL DEFAULT 'ok',
        message     TEXT NOT NULL DEFAULT '',
        ip          TEXT NOT NULL DEFAULT '',
        ts          TEXT NOT NULL
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_agents_code ON agent_heartbeats (code)",
    "CREATE INDEX IF NOT EXISTS idx_agents_ts   ON agent_heartbeats (ts)",
    """
    CREATE TABLE IF NOT EXISTS links (
        code        TEXT PRIMARY KEY,
        label       TEXT NOT NULL DEFAULT '',
        school_code TEXT NOT NULL DEFAULT '',
        created_at  TEXT NOT NULL,
        created_by  TEXT NOT NULL DEFAULT '',
        expires_at  TEXT,
        revoked_at  TEXT,
        do_sync     INTEGER NOT NULL DEFAULT 1,
        do_update   INTEGER NOT NULL DEFAULT 1,
        relaunch    INTEGER NOT NULL DEFAULT 1
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS runs (
        id                 TEXT PRIMARY KEY,
        token_hash         TEXT NOT NULL,
        link_code          TEXT NOT NULL,
        school_code        TEXT NOT NULL DEFAULT '',
        hostname           TEXT NOT NULL DEFAULT '',
        os                 TEXT NOT NULL DEFAULT '',
        os_version         TEXT NOT NULL DEFAULT '',
        arch               TEXT NOT NULL DEFAULT '',
        username           TEXT NOT NULL DEFAULT '',
        is_admin           INTEGER NOT NULL DEFAULT 0,
        ip                 TEXT NOT NULL DEFAULT '',
        script_version     TEXT NOT NULL DEFAULT '',
        install_dir        TEXT NOT NULL DEFAULT '',
        app_version_before TEXT NOT NULL DEFAULT '',
        app_version_after  TEXT NOT NULL DEFAULT '',
        latest_version     TEXT NOT NULL DEFAULT '',
        status             TEXT NOT NULL DEFAULT 'running',
        step               TEXT NOT NULL DEFAULT '',
        progress           INTEGER NOT NULL DEFAULT 0,
        message            TEXT NOT NULL DEFAULT '',
        started_at         TEXT NOT NULL,
        updated_at         TEXT NOT NULL,
        finished_at        TEXT,
        snapshots          TEXT NOT NULL DEFAULT '[]'
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_runs_started ON runs (started_at)",
    "CREATE INDEX IF NOT EXISTS idx_runs_link ON runs (link_code)",
    """
    CREATE TABLE IF NOT EXISTS events (
        id      INTEGER PRIMARY KEY AUTOINCREMENT,
        run_id  TEXT NOT NULL,
        at      TEXT NOT NULL,
        level   TEXT NOT NULL DEFAULT 'info',
        step    TEXT NOT NULL DEFAULT '',
        message TEXT NOT NULL DEFAULT ''
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_events_run ON events (run_id, id)",
)


class FleetError(Exception):
    def __init__(self, status_code: int, message: str) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.message = message


# --------------------------------------------------------------------------- #
# Plumbing
# --------------------------------------------------------------------------- #


def fleet_dir() -> Path:
    configured = Path(settings.fleet_dir)
    path = configured if configured.is_absolute() else _BACKEND_ROOT / configured
    path.mkdir(parents=True, exist_ok=True)
    return path


def snapshots_dir(run_id: str) -> Path:
    path = fleet_dir() / "snapshots" / run_id
    path.mkdir(parents=True, exist_ok=True)
    return path


_ready: set[str] = set()


@contextmanager
def _db() -> Iterator[sqlite3.Connection]:
    path = str(fleet_dir() / "fleet.db")
    with _LOCK:
        conn = sqlite3.connect(path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            if path not in _ready:
                conn.execute("PRAGMA journal_mode=WAL")
                for statement in _SCHEMA:
                    conn.execute(statement)
                _ready.add(path)
            yield conn
            conn.commit()
        finally:
            conn.close()


def now() -> datetime:
    return datetime.now(timezone.utc)


def iso(moment: datetime | None) -> str | None:
    return moment.astimezone(timezone.utc).isoformat().replace("+00:00", "Z") if moment else None


def parse_iso(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def clip(value: Any, limit: int) -> str:
    return str(value if value is not None else "").replace("\x00", "").strip()[:limit]


# --------------------------------------------------------------------------- #
# Links
# --------------------------------------------------------------------------- #


def _link_json(row: sqlite3.Row, runs: int = 0) -> dict[str, Any]:
    expires = parse_iso(row["expires_at"])
    if row["revoked_at"]:
        state = "revoked"
    elif expires is not None and expires <= now():
        state = "expired"
    else:
        state = "active"
    return {
        "code": row["code"],
        "label": row["label"],
        "schoolCode": row["school_code"],
        "createdAt": row["created_at"],
        "createdBy": row["created_by"],
        "expiresAt": row["expires_at"],
        "revokedAt": row["revoked_at"],
        "state": state,
        "sync": bool(row["do_sync"]),
        "update": bool(row["do_update"]),
        "relaunch": bool(row["relaunch"]),
        "runs": runs,
    }


def create_link(
    *,
    label: str = "",
    school_code: str = "",
    expires_days: int = 7,
    sync: bool = True,
    update: bool = True,
    relaunch: bool = True,
    actor: str = "",
) -> dict[str, Any]:
    if expires_days < 0 or expires_days > 365:
        raise FleetError(400, "A link lasts between 0 (never expires) and 365 days.")
    if not sync and not update:
        raise FleetError(400, "A link must sync data, update the app, or both.")
    created = now()
    expires = iso(created + timedelta(days=expires_days)) if expires_days else None
    with _db() as conn:
        for _ in range(8):
            code = "".join(secrets.choice(_CODE_ALPHABET) for _ in range(CODE_LENGTH))
            try:
                conn.execute(
                    "INSERT INTO links (code, label, school_code, created_at, created_by, "
                    "expires_at, do_sync, do_update, relaunch) VALUES (?,?,?,?,?,?,?,?,?)",
                    (
                        code,
                        clip(label, 120),
                        clip(school_code, 64),
                        iso(created),
                        clip(actor, 191),
                        expires,
                        int(sync),
                        int(update),
                        int(relaunch),
                    ),
                )
                break
            except sqlite3.IntegrityError:
                continue
        else:  # pragma: no cover - 31^10 codes
            raise FleetError(500, "Could not pick a free link code.")
        row = conn.execute("SELECT * FROM links WHERE code = ?", (code,)).fetchone()
    return _link_json(row)


def list_links() -> list[dict[str, Any]]:
    with _db() as conn:
        rows = conn.execute(
            "SELECT l.*, (SELECT COUNT(*) FROM runs r WHERE r.link_code = l.code) AS n "
            "FROM links l ORDER BY l.created_at DESC LIMIT 200"
        ).fetchall()
    return [_link_json(row, row["n"]) for row in rows]


def revoke_link(code: str) -> dict[str, Any]:
    with _db() as conn:
        conn.execute(
            "UPDATE links SET revoked_at = COALESCE(revoked_at, ?) WHERE code = ?",
            (iso(now()), code),
        )
        row = conn.execute("SELECT * FROM links WHERE code = ?", (code,)).fetchone()
    if row is None:
        raise FleetError(404, "That rollout link does not exist.")
    return _link_json(row)


def usable_link(code: str) -> dict[str, Any]:
    """The link a pasted command names, or FleetError when it cannot be used."""
    if not code or len(code) > 32 or any(c not in _CODE_ALPHABET for c in code):
        raise FleetError(404, "This Kontaa command is not valid. Copy it again from the panel.")
    with _db() as conn:
        row = conn.execute("SELECT * FROM links WHERE code = ?", (code,)).fetchone()
    if row is None:
        raise FleetError(404, "This Kontaa command is not valid. Copy it again from the panel.")
    link = _link_json(row)
    if link["state"] == "revoked":
        raise FleetError(403, "This Kontaa command was switched off in the panel.")
    if link["state"] == "expired":
        raise FleetError(403, "This Kontaa command has expired. Ask for a new one.")
    return link


# --------------------------------------------------------------------------- #
# Runs
# --------------------------------------------------------------------------- #

_RUN_FIELDS = {
    "hostname": 128,
    "os": 32,
    "os_version": 160,
    "arch": 32,
    "username": 128,
    "script_version": 16,
    "install_dir": 512,
    "app_version_before": 32,
    "latest_version": 32,
}


def _run_json(row: sqlite3.Row) -> dict[str, Any]:
    status = row["status"]
    updated = parse_iso(row["updated_at"])
    stale = status == "running" and updated is not None and now() - updated > STALE_AFTER
    try:
        snapshots = json.loads(row["snapshots"] or "[]")
    except ValueError:
        snapshots = []
    return {
        "id": row["id"],
        "linkCode": row["link_code"],
        "schoolCode": row["school_code"],
        "hostname": row["hostname"],
        "os": row["os"],
        "osVersion": row["os_version"],
        "arch": row["arch"],
        "username": row["username"],
        "isAdmin": bool(row["is_admin"]),
        "ip": row["ip"],
        "scriptVersion": row["script_version"],
        "installDir": row["install_dir"],
        "appVersionBefore": row["app_version_before"],
        "appVersionAfter": row["app_version_after"],
        "latestVersion": row["latest_version"],
        "status": "lost" if stale else status,
        "step": row["step"],
        "progress": row["progress"],
        "message": row["message"],
        "startedAt": row["started_at"],
        "updatedAt": row["updated_at"],
        "finishedAt": row["finished_at"],
        "snapshots": snapshots,
    }


def start_run(link: dict[str, Any], fields: dict[str, Any], *, ip: str, is_admin: bool) -> tuple[dict, str]:
    """Registers a machine's run. Returns the run and its bearer token."""
    run_id = secrets.token_hex(8)
    token = secrets.token_urlsafe(32)
    stamp = iso(now())
    values = {key: clip(fields.get(key), limit) for key, limit in _RUN_FIELDS.items()}
    with _db() as conn:
        conn.execute(
            "INSERT INTO runs (id, token_hash, link_code, school_code, hostname, os, os_version, "
            "arch, username, is_admin, ip, script_version, install_dir, app_version_before, "
            "latest_version, status, step, started_at, updated_at) "
            "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,'running','start',?,?)",
            (
                run_id,
                _hash(token),
                link["code"],
                link["schoolCode"],
                values["hostname"],
                values["os"],
                values["os_version"],
                values["arch"],
                values["username"],
                int(is_admin),
                clip(ip, 64),
                values["script_version"],
                values["install_dir"],
                values["app_version_before"],
                values["latest_version"],
                stamp,
                stamp,
            ),
        )
        conn.execute(
            "INSERT INTO events (run_id, at, level, step, message) VALUES (?,?,?,?,?)",
            (run_id, stamp, "info", "start", f"Connected from {values['hostname'] or 'a computer'}"),
        )
        row = conn.execute("SELECT * FROM runs WHERE id = ?", (run_id,)).fetchone()
    return _run_json(row), token


def authorised_run(run_id: str, token: str) -> dict[str, Any]:
    with _db() as conn:
        row = conn.execute("SELECT * FROM runs WHERE id = ?", (run_id,)).fetchone()
    if row is None or not token or not secrets.compare_digest(row["token_hash"], _hash(token)):
        raise FleetError(401, "This run is not known to the server.")
    if row["finished_at"]:
        raise FleetError(409, "This run has already finished.")
    return _run_json(row)


def record_event(
    run_id: str,
    *,
    level: str = "info",
    step: str = "",
    message: str = "",
    progress: int | None = None,
    status: str | None = None,
    install_dir: str | None = None,
    app_version_after: str | None = None,
    school_code: str | None = None,
) -> dict[str, Any]:
    level = level if level in EVENT_LEVELS else "info"
    if status is not None and status not in RUN_STATUSES:
        raise FleetError(400, "Unknown run status.")
    stamp = iso(now())
    sets = ["updated_at = ?"]
    params: list[Any] = [stamp]
    if step:
        sets.append("step = ?")
        params.append(clip(step, 40))
    if message:
        sets.append("message = ?")
        params.append(clip(message, 500))
    if progress is not None:
        sets.append("progress = ?")
        params.append(max(0, min(100, int(progress))))
    if install_dir:
        sets.append("install_dir = ?")
        params.append(clip(install_dir, 512))
    if app_version_after:
        sets.append("app_version_after = ?")
        params.append(clip(app_version_after, 32))
    if school_code:
        sets.append("school_code = CASE WHEN school_code = '' THEN ? ELSE school_code END")
        params.append(clip(school_code, 64))
    if status is not None:
        sets.append("status = ?")
        params.append(status)
        if status != "running":
            sets.append("finished_at = ?")
            params.append(stamp)
    params.append(run_id)
    with _db() as conn:
        if message:
            conn.execute(
                "INSERT INTO events (run_id, at, level, step, message) VALUES (?,?,?,?,?)",
                (run_id, stamp, level, clip(step, 40), clip(message, 2000)),
            )
        conn.execute(f"UPDATE runs SET {', '.join(sets)} WHERE id = ?", params)
        row = conn.execute("SELECT * FROM runs WHERE id = ?", (run_id,)).fetchone()
    return _run_json(row)


def add_snapshot(run_id: str, summary: dict[str, Any]) -> None:
    with _db() as conn:
        row = conn.execute("SELECT snapshots FROM runs WHERE id = ?", (run_id,)).fetchone()
        try:
            items = json.loads(row["snapshots"] or "[]") if row else []
        except ValueError:
            items = []
        items.append(summary)
        conn.execute(
            "UPDATE runs SET snapshots = ?, updated_at = ? WHERE id = ?",
            (json.dumps(items), iso(now()), run_id),
        )


def list_runs(limit: int = 100, link_code: str | None = None) -> list[dict[str, Any]]:
    limit = max(1, min(500, limit))
    with _db() as conn:
        if link_code:
            rows = conn.execute(
                "SELECT * FROM runs WHERE link_code = ? ORDER BY started_at DESC LIMIT ?",
                (link_code, limit),
            ).fetchall()
        else:
            rows = conn.execute(
                "SELECT * FROM runs ORDER BY started_at DESC LIMIT ?", (limit,)
            ).fetchall()
    return [_run_json(row) for row in rows]


def get_run(run_id: str, after_event: int = 0) -> dict[str, Any]:
    with _db() as conn:
        row = conn.execute("SELECT * FROM runs WHERE id = ?", (run_id,)).fetchone()
        if row is None:
            raise FleetError(404, "That run does not exist.")
        events = conn.execute(
            "SELECT id, at, level, step, message FROM events WHERE run_id = ? AND id > ? "
            "ORDER BY id LIMIT 2000",
            (run_id, max(0, after_event)),
        ).fetchall()
    run = _run_json(row)
    run["events"] = [dict(e) for e in events]
    return run


# --------------------------------------------------------------------------- #
# Update-agent heartbeats
# --------------------------------------------------------------------------- #


def record_agent_heartbeat(machine_id: str, code: str, data: dict) -> None:
    with _db() as db:
        db.execute(
            """
            INSERT INTO agent_heartbeats
                (machine_id, code, hostname, platform, version, status, message, ip, ts)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(machine_id) DO UPDATE SET
                code=excluded.code, hostname=excluded.hostname,
                platform=excluded.platform, version=excluded.version,
                status=excluded.status, message=excluded.message,
                ip=excluded.ip, ts=excluded.ts
            """,
            (
                clip(machine_id, 128) or secrets.token_hex(16),
                clip(code, 32),
                clip(data.get("hostname"), 200),
                clip(data.get("platform"), 50),
                clip(data.get("version"), 50),
                clip(data.get("status"), 50),
                clip(data.get("message"), 500),
                clip(data.get("ip"), 50),
                iso(now()),
            ),
        )


def list_agents(limit: int = 500) -> list[dict]:
    with _db() as db:
        rows = db.execute(
            """
            SELECT machine_id, code, hostname, platform, version,
                   status, message, ip, ts
            FROM agent_heartbeats ORDER BY ts DESC LIMIT ?
            """,
            (limit,),
        ).fetchall()
    return [dict(r) for r in rows]


def prune_snapshots() -> int:
    """Deletes snapshot folders older than FLEET_SNAPSHOT_KEEP_DAYS."""
    keep = settings.fleet_snapshot_keep_days
    if keep <= 0:
        return 0
    cutoff = (now() - timedelta(days=keep)).timestamp()
    removed = 0
    root = fleet_dir() / "snapshots"
    if not root.is_dir():
        return 0
    for folder in root.iterdir():
        try:
            if folder.is_dir() and folder.stat().st_mtime < cutoff:
                for child in folder.iterdir():
                    child.unlink()
                folder.rmdir()
                removed += 1
        except OSError:
            continue
    return removed
