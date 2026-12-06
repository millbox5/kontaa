"""Support issues: what a school's computer was told when it could not work.

Check-in answers a refused computer with HTTP 200 and a reason, and until now
nothing else ever heard about it, so the only way an operator learned that a
school was stuck was a phone call. This module keeps one row per computer and
reason, counts repeats, and closes the row by itself the next time that computer
checks in successfully. It needs no change in the apps: the server already sees
every refusal, it just was not writing it down.

Recording is best effort. A check-in must never fail, slow down or change its
answer because this table could not be written.
"""

from __future__ import annotations

import hashlib
import logging
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Protocol

from app import db

log = logging.getLogger(__name__)

OPEN = "open"
RESOLVED = "resolved"
DISMISSED = "dismissed"
STATUSES = (OPEN, RESOLVED, DISMISSED)

REASONS = ("inactive", "device_revoked", "seat_limit", "no_school", "school_missing")


@dataclass(frozen=True)
class IssueReport:
    """One refused check-in, as the server saw it."""

    reason: str
    school_id: str = ""
    school_code: str = ""
    user_id: str = ""
    install_id: str = ""
    machine_id: str = ""
    device_label: str = ""
    app_version: str = ""
    kind: str = "computer"
    plan: str = ""
    seats: int = 0
    seats_used: int = 0
    message: str = ""
    ip: str = ""


class IssueRecorder(Protocol):
    def record(self, report: IssueReport) -> None: ...

    def resolve_device(self, install_id: str) -> None: ...


def issue_key(report: IssueReport) -> str:
    """The same computer hitting the same wall is one issue, however often."""
    raw = "|".join(
        (report.school_code.strip().lower(), report.install_id.strip(), report.reason)
    )
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _clip(value: str, limit: int) -> str:
    return (value or "").strip()[:limit]


def _iso(value: datetime | None) -> str | None:
    if value is None:
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def _public(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": row["id"],
        "reason": row["reason"],
        "schoolId": row["school_id"],
        "schoolCode": row["school_code"],
        "userId": row["user_id"],
        "installId": row["install_id"],
        "machineId": row["machine_id"],
        "deviceLabel": row["device_label"],
        "appVersion": row["app_version"],
        "kind": row["kind"],
        "plan": row["plan"],
        "seats": row["seats"],
        "seatsUsed": row["seats_used"],
        "message": row["message"],
        "status": row["status"],
        "occurrences": row["occurrences"],
        "firstSeen": _iso(row["first_seen"]),
        "lastSeen": _iso(row["last_seen"]),
        "resolvedAt": _iso(row["resolved_at"]),
        "resolvedBy": row["resolved_by"],
        "resolution": row["resolution"],
    }


class IssueStoreUnavailable(RuntimeError):
    """The issue table cannot be reached, so the panel has nothing to show."""


class MySqlIssueStore:
    """The `support_issues` table. Readers raise; the recording paths never do."""

    # ------------------------------------------------------- recording paths
    def record(self, report: IssueReport) -> None:
        if not db.enabled() or report.reason not in REASONS:
            return
        try:
            now = db._to_naive_utc(db.now_utc())
            with db.transaction() as conn, conn.cursor() as cur:
                # MySQL evaluates these assignments left to right and a later
                # one sees the earlier ones' new values, so everything that
                # looks at the old status comes before `status` is rewritten.
                # A resolved issue that comes back starts counting again; a
                # dismissed one keeps counting but stays dismissed.
                cur.execute(
                    "INSERT INTO support_issues "
                    "(issue_key, reason, school_id, school_code, user_id, install_id, "
                    " machine_id, device_label, app_version, kind, plan, seats, "
                    " seats_used, message, ip, status, occurrences, first_seen, last_seen) "
                    "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,'open',1,%s,%s) "
                    "ON DUPLICATE KEY UPDATE "
                    " occurrences = IF(status='resolved', 1, occurrences + 1),"
                    " first_seen = IF(status='resolved', VALUES(first_seen), first_seen),"
                    " resolved_at = IF(status='resolved', NULL, resolved_at),"
                    " resolved_by = IF(status='resolved', '', resolved_by),"
                    " resolution = IF(status='resolved', '', resolution),"
                    " status = IF(status='resolved', 'open', status),"
                    " user_id = VALUES(user_id), machine_id = VALUES(machine_id),"
                    " device_label = VALUES(device_label), app_version = VALUES(app_version),"
                    " kind = VALUES(kind), plan = VALUES(plan), seats = VALUES(seats),"
                    " seats_used = VALUES(seats_used), message = VALUES(message),"
                    " ip = VALUES(ip), last_seen = VALUES(last_seen)",
                    (
                        issue_key(report),
                        report.reason,
                        _clip(report.school_id, 64),
                        _clip(report.school_code, 64),
                        _clip(report.user_id, 64),
                        _clip(report.install_id, 64),
                        _clip(report.machine_id, 128),
                        _clip(report.device_label, 191),
                        _clip(report.app_version, 48),
                        _clip(report.kind, 16) or "computer",
                        _clip(report.plan, 64),
                        max(0, int(report.seats)),
                        max(0, int(report.seats_used)),
                        _clip(report.message, 512),
                        _clip(report.ip, 64),
                        now,
                        now,
                    ),
                )
        except Exception:  # noqa: BLE001 - recording must never touch the check-in
            log.warning("Could not record a support issue", exc_info=True)

    def resolve_device(self, install_id: str) -> None:
        """A computer that checks in successfully has no problem left to report."""
        if not db.enabled() or not install_id.strip():
            return
        try:
            now = db._to_naive_utc(db.now_utc())
            with db.transaction() as conn, conn.cursor() as cur:
                cur.execute(
                    "UPDATE support_issues SET status='resolved', resolved_at=%s, "
                    "resolved_by='system', resolution='The computer checked in successfully.' "
                    "WHERE install_id=%s AND status='open'",
                    (now, _clip(install_id, 64)),
                )
        except Exception:  # noqa: BLE001
            log.warning("Could not close a support issue", exc_info=True)

    # ---------------------------------------------------------- panel paths
    def list(self, *, status: str = OPEN, limit: int = 200) -> dict[str, Any]:
        if not db.enabled():
            raise IssueStoreUnavailable("MySQL is not configured on the licensing server.")
        wanted = status if status in STATUSES else OPEN
        limit = max(1, min(int(limit), 500))
        try:
            with db.connection() as conn, conn.cursor() as cur:
                cur.execute(
                    "SELECT * FROM support_issues WHERE status=%s "
                    "ORDER BY last_seen DESC, id DESC LIMIT %s",
                    (wanted, limit),
                )
                rows = cur.fetchall()
                cur.execute("SELECT status, COUNT(*) AS n FROM support_issues GROUP BY status")
                counts = {row["status"]: int(row["n"]) for row in cur.fetchall()}
        except Exception as exc:  # noqa: BLE001
            raise IssueStoreUnavailable(f"The issue table could not be read: {exc}") from exc
        return {
            "issues": [_public(row) for row in rows],
            "counts": {name: counts.get(name, 0) for name in STATUSES},
        }

    def set_status(
        self, issue_id: int, *, status: str, actor: str, resolution: str = ""
    ) -> bool:
        """Returns False when no such issue exists."""
        if status not in STATUSES:
            raise ValueError("Status must be open, resolved or dismissed.")
        if not db.enabled():
            raise IssueStoreUnavailable("MySQL is not configured on the licensing server.")
        now = db._to_naive_utc(db.now_utc())
        closing = status != OPEN
        with db.transaction() as conn, conn.cursor() as cur:
            cur.execute(
                "UPDATE support_issues SET status=%s, resolved_at=%s, resolved_by=%s, "
                "resolution=%s WHERE id=%s",
                (
                    status,
                    now if closing else None,
                    _clip(actor, 191) if closing else "",
                    _clip(resolution, 255) if closing else "",
                    int(issue_id),
                ),
            )
            return cur.rowcount > 0

    def resolve_school(
        self,
        school_code: str,
        *,
        reasons: list[str],
        actor: str,
        resolution: str,
    ) -> int:
        """Closes a school's open issues, e.g. right after the panel activates it."""
        wanted = [reason for reason in reasons if reason in REASONS] or list(REASONS)
        if not db.enabled():
            raise IssueStoreUnavailable("MySQL is not configured on the licensing server.")
        now = db._to_naive_utc(db.now_utc())
        marks = ",".join(["%s"] * len(wanted))
        with db.transaction() as conn, conn.cursor() as cur:
            cur.execute(
                "UPDATE support_issues SET status='resolved', resolved_at=%s, "
                f"resolved_by=%s, resolution=%s WHERE school_code=%s AND status='open' "
                f"AND reason IN ({marks})",
                (now, _clip(actor, 191), _clip(resolution, 255), _clip(school_code, 64), *wanted),
            )
            return cur.rowcount
