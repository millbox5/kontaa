"""Reading a school computer's database snapshot, and replaying its outbox.

The rollout CLI uploads each local ``*.db`` (plus its ``-wal``, when the app
left one) before it touches the installed app. Here the server:

1. opens a private copy and checks it is a healthy Kontaa database;
2. summarises it for the panel — school, record counts, unsynced changes;
3. replays every row still waiting in ``sync_queue`` (the app deletes a row
   once the cloud accepts it, so whatever is left never arrived) through the
   same engine ``/api/v1/sync/push`` uses, as the school's administrator.

Replaying is idempotent: records upsert by id, so when the updated app later
pushes the same outbox itself, nothing is duplicated.
"""

from __future__ import annotations

import json
import logging
import shutil
import sqlite3
import tempfile
from pathlib import Path
from typing import Any

from app import db

log = logging.getLogger("rssms.fleet")

#: Tables counted for the panel, in the order they are shown.
COUNTED_TABLES = (
    "items",
    "stock_movements",
    "requisitions",
    "stock_takes",
    "suppliers",
    "stores",
    "categories",
    "users",
    "departments",
)

MAX_REASONS = 25


class SnapshotError(Exception):
    pass


def _tables(conn: sqlite3.Connection) -> set[str]:
    return {
        row[0]
        for row in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")
    }


def _first(conn: sqlite3.Connection, sql: str) -> sqlite3.Row | None:
    try:
        return conn.execute(sql).fetchone()
    except sqlite3.DatabaseError:
        return None


def read_snapshot(db_path: Path, wal_path: Path | None = None) -> tuple[dict[str, Any], list[dict]]:
    """Summarise a snapshot and return ``(summary, outbox)``.

    Works on a throw-away copy so the WAL can be folded in without touching the
    uploaded originals, which stay on disk as the school's server-side backup.
    """
    work = Path(tempfile.mkdtemp(prefix="kontaa-snap-"))
    try:
        target = work / "snapshot.db"
        shutil.copyfile(db_path, target)
        if wal_path is not None and wal_path.is_file():
            shutil.copyfile(wal_path, work / "snapshot.db-wal")
        with target.open("rb") as handle:
            if handle.read(16) != b"SQLite format 3\x00":
                raise SnapshotError("The uploaded file is not a SQLite database.")

        conn = sqlite3.connect(str(target))
        conn.row_factory = sqlite3.Row
        try:
            # The file came from a machine we do not control: never run its
            # triggers or views' functions with elevated trust.
            conn.execute("PRAGMA trusted_schema = OFF")
            try:
                check = conn.execute("PRAGMA quick_check").fetchone()[0]
            except sqlite3.DatabaseError as exc:
                raise SnapshotError(f"The database could not be read: {exc}") from exc
            tables = _tables(conn)
            if "sync_queue" not in tables or "school" not in tables:
                raise SnapshotError("This is not a Kontaa database.")

            school = _first(conn, "SELECT name, code FROM school LIMIT 1")
            install = _first(conn, "SELECT install_id, machine_id FROM install LIMIT 1")
            counts: dict[str, int] = {}
            for table in COUNTED_TABLES:
                if table not in tables:
                    continue
                try:
                    counts[table] = int(conn.execute(f'SELECT COUNT(*) FROM "{table}"').fetchone()[0])
                except sqlite3.DatabaseError:
                    continue

            outbox: list[dict] = []
            by_entity: dict[str, int] = {}
            for row in conn.execute(
                "SELECT entity, entity_id, operation, payload, state, attempts, last_error, "
                "priority, queued_at FROM sync_queue ORDER BY priority ASC, queued_at ASC"
            ):
                try:
                    payload = json.loads(row["payload"] or "{}")
                except ValueError:
                    payload = None
                outbox.append(
                    {
                        "entity": row["entity"],
                        "id": row["entity_id"],
                        "operation": row["operation"],
                        "payload": payload if isinstance(payload, dict) else None,
                        "state": row["state"],
                        "lastError": row["last_error"],
                        "queuedAt": row["queued_at"],
                    }
                )
                by_entity[row["entity"]] = by_entity.get(row["entity"], 0) + 1
            stuck = sum(1 for item in outbox if item["state"] == "failed")
        finally:
            conn.close()
    finally:
        shutil.rmtree(work, ignore_errors=True)

    summary = {
        "schoolName": (school["name"] if school else "") or "",
        "schoolCode": (school["code"] if school else "") or "",
        "installId": (install["install_id"] if install else "") or "",
        "healthy": check == "ok",
        "check": check,
        "counts": counts,
        "unsynced": len(outbox),
        "unsyncedByEntity": by_entity,
        "stuck": stuck,
    }
    return summary, outbox


# --------------------------------------------------------------------------- #
# Replay
# --------------------------------------------------------------------------- #


def _school_admin(conn: Any, school_code: str) -> dict | None:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT record_id FROM users WHERE school_code = %s AND role = 'school_admin' "
            "AND status = 'active' AND is_active = 1 AND deactivated_at IS NULL "
            "ORDER BY record_id LIMIT 1",
            (school_code,),
        )
        row = cur.fetchone()
    return row


def replay_outbox(school_code: str, outbox: list[dict]) -> dict[str, Any]:
    """Push a snapshot's unsynced changes to the cloud for [school_code].

    Never raises: the result says what happened so the CLI and panel can show
    it, and the run carries on to the update either way (the data stays on the
    computer and in the uploaded snapshot).
    """
    result: dict[str, Any] = {
        "state": "skipped",
        "accepted": 0,
        "rejected": 0,
        "skipped": 0,
        "reasons": [],
        "message": "",
    }
    if not outbox:
        result.update(state="done", message="Nothing was waiting to sync.")
        return result
    if not school_code:
        result["message"] = "The database names no school, so its changes were kept but not synced."
        return result
    if not db.enabled():
        result["message"] = "The cloud database is not configured on this server."
        return result

    from app.api.realtime import hub
    from app.sync import auth as sync_auth
    from app.sync import engine

    order = {name: index for index, name in enumerate(engine.SYNC_ENTITIES)}
    items = sorted(
        (item for item in outbox if item["entity"] in order and item["payload"] is not None),
        key=lambda item: order[item["entity"]],
    )
    result["skipped"] = len(outbox) - len(items)
    frames: list[dict[str, Any]] = []

    try:
        with db.connection() as conn:
            admin = _school_admin(conn, school_code)
            if admin is None:
                result["message"] = (
                    f"School {school_code} has no active administrator in the cloud, "
                    "so its changes were kept but not synced."
                )
                return result
            user = sync_auth._load_user(conn, admin["record_id"])
            if user is None or sync_auth.deactivation_reason(user):
                result["message"] = f"School {school_code} is paused in the cloud; nothing was synced."
                return result
            auth = sync_auth.build_auth(conn, user)

            for item in items:
                operation = item["operation"] if item["operation"] in ("create", "update", "delete") else "update"
                conn.begin()
                try:
                    effective = engine.push_one(conn, auth, item["entity"], item["payload"], operation)
                    conn.commit()
                    result["accepted"] += 1
                    frames.append(
                        {
                            "collection": item["entity"],
                            "recordId": effective or item["id"],
                            "action": "delete" if operation == "delete" else "update",
                        }
                    )
                except Exception as exc:  # engine.SyncError or a data problem
                    conn.rollback()
                    result["rejected"] += 1
                    if len(result["reasons"]) < MAX_REASONS:
                        result["reasons"].append(f"{item['entity']}/{item['id']}: {exc}")
    except Exception as exc:  # pragma: no cover - network/credentials
        log.exception("fleet replay failed for %s", school_code)
        result.update(state="error", message=f"The cloud database could not be reached: {exc}")
        return result

    if frames:
        try:
            hub.broadcast(school_code, frames)
        except Exception:  # pragma: no cover - realtime must never fail a sync
            pass
    result["state"] = "done"
    parts = [f"{result['accepted']} change(s) synced"]
    if result["rejected"]:
        parts.append(f"{result['rejected']} refused")
    if result["skipped"]:
        parts.append(f"{result['skipped']} device-only")
    result["message"] = ", ".join(parts) + "."
    return result
