from __future__ import annotations

import json
import uuid
from datetime import datetime
from typing import Any, Iterable

from app import db


def new_id() -> str:
    return str(uuid.uuid4())


class LicenceStore:
    """All SQL for the licensing subsystem.

    Every method takes an open connection so the service can hold one
    transaction around a seat count, a code claim and a device insert.
    """

    # ------------------------------------------------------------- licences
    def insert_licence(
        self,
        conn: Any,
        *,
        licence_id: str,
        school_code: str,
        school_name: str,
        plan: str,
        seats: int,
        issued_at: datetime,
        expires_at: datetime,
        issued_to: str,
        notes: str,
        features: Iterable[str],
        status: str = "active",
    ) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licences "
                "(licence_id, school_code, school_name, plan, seats, issued_at, "
                " expires_at, issued_to, notes, features, status, created_at) "
                "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                (
                    licence_id,
                    school_code,
                    school_name,
                    plan,
                    seats,
                    db._to_naive_utc(issued_at),
                    db._to_naive_utc(expires_at),
                    issued_to,
                    notes,
                    json.dumps(list(features)),
                    status,
                    db._to_naive_utc(db.now_utc()),
                ),
            )

    def get_licence(
        self, conn: Any, licence_id: str, *, for_update: bool = False
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licences WHERE licence_id=%s"
                + (" FOR UPDATE" if for_update else ""),
                (licence_id,),
            )
            return cur.fetchone()

    def list_licences(self, conn: Any, *, limit: int = 200) -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licences ORDER BY created_at DESC LIMIT %s",
                (max(1, min(limit, 1000)),),
            )
            return list(cur.fetchall())

    def update_licence_status(
        self,
        conn: Any,
        licence_id: str,
        *,
        status: str,
        reason: str = "",
        suspended: bool = False,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            if suspended:
                cur.execute(
                    "UPDATE licences SET status=%s, suspended_at=%s, "
                    "suspended_reason=%s WHERE licence_id=%s",
                    (status, now, reason[:255], licence_id),
                )
            elif status == "revoked":
                cur.execute(
                    "UPDATE licences SET status=%s, revoked_at=%s, "
                    "revoked_reason=%s WHERE licence_id=%s",
                    (status, now, reason[:255], licence_id),
                )
            else:
                cur.execute(
                    "UPDATE licences SET status=%s, suspended_at=NULL, "
                    "suspended_reason=NULL WHERE licence_id=%s",
                    (status, licence_id),
                )

    def extend_licence(self, conn: Any, licence_id: str, expires_at: datetime) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licences SET expires_at=%s, status='active', "
                "suspended_at=NULL, suspended_reason=NULL WHERE licence_id=%s",
                (db._to_naive_utc(expires_at), licence_id),
            )

    def set_licence_seats(self, conn: Any, licence_id: str, seats: int) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licences SET seats=%s WHERE licence_id=%s", (int(seats), licence_id)
            )

    def set_licence_plan(self, conn: Any, licence_id: str, plan_code: str | None) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licences SET plan_code=%s WHERE licence_id=%s",
                (plan_code, licence_id),
            )

    def latest_licence_for_school(
        self, conn: Any, school_code: str
    ) -> dict[str, Any] | None:
        """The school's licence that is still running longest (not revoked)."""
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licences WHERE school_code=%s AND status<>'revoked' "
                "ORDER BY expires_at DESC LIMIT 1",
                (school_code,),
            )
            return cur.fetchone()

    def count_licences(self, conn: Any) -> int:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) AS n FROM licences")
            row = cur.fetchone()
            return int(row["n"]) if row else 0

    # ---------------------------------------------------------------- codes
    def insert_codes(
        self,
        conn: Any,
        licence_id: str,
        codes: list[tuple[str, str, int]],
        *,
        replaces: str | None = None,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            for code_id, digest, seat_no in codes:
                cur.execute(
                    "INSERT INTO licence_codes "
                    "(id, licence_id, code_hash, seat_no, status, created_at, replaces) "
                    "VALUES (%s,%s,%s,%s,'active',%s,%s)",
                    (code_id, licence_id, digest, seat_no, now, replaces),
                )

    def find_code(
        self, conn: Any, digest: str, *, for_update: bool = False
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_codes WHERE code_hash=%s"
                + (" FOR UPDATE" if for_update else ""),
                (digest,),
            )
            return cur.fetchone()

    def list_codes(self, conn: Any, licence_id: str) -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, licence_id, seat_no, status, device_id, device_name, "
                "created_at, activated_at, last_seen_at, revoked_at, replaces "
                "FROM licence_codes WHERE licence_id=%s ORDER BY seat_no",
                (licence_id,),
            )
            return list(cur.fetchall())

    def revoked_device_code(self, conn: Any, licence_id: str) -> dict[str, Any] | None:
        """A used seat whose computer was deactivated, so it can be reused."""
        with conn.cursor() as cur:
            cur.execute(
                "SELECT c.id, c.licence_id, c.seat_no, c.status, c.device_id "
                "FROM licence_codes c "
                "JOIN licence_devices d ON d.id = c.device_id "
                "WHERE c.licence_id=%s AND c.status IN ('used','revoked') "
                "AND d.status='revoked' "
                "AND NOT EXISTS ("
                "  SELECT 1 FROM licence_codes c2 "
                "  WHERE c2.licence_id = c.licence_id AND c2.seat_no = c.seat_no "
                "  AND c2.id <> c.id AND c2.status IN ('active','used')"
                ") "
                "ORDER BY c.seat_no LIMIT 1",
                (licence_id,),
            )
            return cur.fetchone()

    def claim_code(
        self,
        conn: Any,
        code_id: str,
        *,
        device_id: str,
        fingerprint: str,
        device_name: str,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_codes SET status='used', device_id=%s, "
                "device_fingerprint=%s, device_name=%s, activated_at=%s, "
                "last_seen_at=%s WHERE id=%s AND status='active'",
                (device_id, fingerprint, device_name[:191], now, now, code_id),
            )
            if cur.rowcount != 1:
                raise RuntimeError("code was claimed by another request")

    def revoke_code(self, conn: Any, code_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_codes SET status='revoked', revoked_at=%s "
                "WHERE id=%s",
                (db._to_naive_utc(db.now_utc()), code_id),
            )

    def touch_code_for_device(self, conn: Any, device_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_codes SET last_seen_at=%s WHERE device_id=%s",
                (db._to_naive_utc(db.now_utc()), device_id),
            )

    # -------------------------------------------------------------- devices
    def find_device_by_fingerprint(
        self,
        conn: Any,
        licence_id: str,
        fingerprint: str,
        *,
        for_update: bool = False,
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_devices "
                "WHERE licence_id=%s AND device_fingerprint=%s"
                + (" FOR UPDATE" if for_update else ""),
                (licence_id, fingerprint),
            )
            return cur.fetchone()

    def get_device(
        self, conn: Any, device_id: str, *, for_update: bool = False
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_devices WHERE id=%s"
                + (" FOR UPDATE" if for_update else ""),
                (device_id,),
            )
            return cur.fetchone()

    def list_devices(self, conn: Any, licence_id: str) -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_devices WHERE licence_id=%s "
                "ORDER BY activated_at",
                (licence_id,),
            )
            return list(cur.fetchall())

    def count_active_devices(self, conn: Any, licence_id: str) -> int:
        """Active computers: the devices that hold a seat. Phones do not."""
        with conn.cursor() as cur:
            cur.execute(
                "SELECT COUNT(*) AS n FROM licence_devices "
                "WHERE licence_id=%s AND status='active' AND kind<>'phone'",
                (licence_id,),
            )
            row = cur.fetchone()
            return int(row["n"]) if row else 0

    def count_active_phones(self, conn: Any, licence_id: str) -> int:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT COUNT(*) AS n FROM licence_devices "
                "WHERE licence_id=%s AND status='active' AND kind='phone'",
                (licence_id,),
            )
            row = cur.fetchone()
            return int(row["n"]) if row else 0

    def insert_phone(
        self,
        conn: Any,
        *,
        device_id: str,
        licence_id: str,
        paired_by: str,
        fingerprint: str,
        machine_id: str,
        device_name: str,
        install_id: str,
        app_version: str,
    ) -> None:
        """A phone activated from a computer's QR code. It holds no seat."""
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licence_devices "
                "(id, licence_id, seat_id, device_fingerprint, machine_id, "
                " device_name, install_id, app_version, status, activated_at, "
                " last_seen_at, kind, paired_by) "
                "VALUES (%s,%s,NULL,%s,%s,%s,%s,%s,'active',%s,%s,'phone',%s)",
                (
                    device_id,
                    licence_id,
                    fingerprint,
                    machine_id,
                    device_name[:191],
                    install_id,
                    app_version[:64],
                    now,
                    now,
                    paired_by,
                ),
            )

    def reactivate_phone(
        self,
        conn: Any,
        device_id: str,
        *,
        paired_by: str,
        device_name: str,
        install_id: str,
        app_version: str,
    ) -> None:
        """A phone that was unpaired (or reinstalled) and is paired again."""
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='active', kind='phone', "
                "seat_id=NULL, paired_by=%s, device_name=%s, install_id=%s, "
                "app_version=%s, activated_at=%s, last_seen_at=%s, "
                "revoked_at=NULL, revoked_reason=NULL WHERE id=%s",
                (
                    paired_by,
                    device_name[:191],
                    install_id,
                    app_version[:64],
                    now,
                    now,
                    device_id,
                ),
            )

    # ------------------------------------------------------------- pairings
    def create_pairing(
        self,
        conn: Any,
        *,
        pairing_id: str,
        licence_id: str,
        device_id: str,
        digest: str,
        expires_at: datetime,
    ) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licence_pairings "
                "(id, licence_id, device_id, token_hash, created_at, expires_at) "
                "VALUES (%s,%s,%s,%s,%s,%s)",
                (
                    pairing_id,
                    licence_id,
                    device_id,
                    digest,
                    db._to_naive_utc(db.now_utc()),
                    db._to_naive_utc(expires_at),
                ),
            )

    def find_pairing(
        self, conn: Any, digest: str, *, for_update: bool = False
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_pairings WHERE token_hash=%s"
                + (" FOR UPDATE" if for_update else ""),
                (digest,),
            )
            return cur.fetchone()

    def use_pairing(self, conn: Any, pairing_id: str, device_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_pairings SET used_at=%s, used_by_device_id=%s "
                "WHERE id=%s",
                (db._to_naive_utc(db.now_utc()), device_id, pairing_id),
            )

    def insert_device(
        self,
        conn: Any,
        *,
        device_id: str,
        licence_id: str,
        seat_id: str,
        fingerprint: str,
        machine_id: str,
        device_name: str,
        install_id: str,
        app_version: str,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licence_devices "
                "(id, licence_id, seat_id, device_fingerprint, machine_id, "
                " device_name, install_id, app_version, status, activated_at, "
                " last_seen_at) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,'active',%s,%s)",
                (
                    device_id,
                    licence_id,
                    seat_id,
                    fingerprint,
                    machine_id,
                    device_name[:191],
                    install_id,
                    app_version[:64],
                    now,
                    now,
                ),
            )

    def activate_existing_device(
        self,
        conn: Any,
        device_id: str,
        *,
        seat_id: str,
        fingerprint: str,
        machine_id: str,
        device_name: str,
        install_id: str,
        app_version: str,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='active', seat_id=%s, "
                "device_fingerprint=%s, machine_id=%s, device_name=%s, "
                "install_id=%s, app_version=%s, activated_at=%s, "
                "last_seen_at=%s, revoked_at=NULL, revoked_reason=NULL, "
                "pending_fingerprint=NULL WHERE id=%s",
                (
                    seat_id,
                    fingerprint,
                    machine_id,
                    device_name[:191],
                    install_id,
                    app_version[:64],
                    now,
                    now,
                    device_id,
                ),
            )

    def touch_device(
        self,
        conn: Any,
        device_id: str,
        *,
        app_version: str = "",
        fingerprint: str | None = None,
    ) -> None:
        with conn.cursor() as cur:
            if fingerprint is None:
                cur.execute(
                    "UPDATE licence_devices SET last_seen_at=%s, app_version=%s "
                    "WHERE id=%s",
                    (db._to_naive_utc(db.now_utc()), app_version[:64], device_id),
                )
            else:
                cur.execute(
                    "UPDATE licence_devices SET last_seen_at=%s, app_version=%s, "
                    "device_fingerprint=%s WHERE id=%s",
                    (
                        db._to_naive_utc(db.now_utc()),
                        app_version[:64],
                        fingerprint,
                        device_id,
                    ),
                )

    def set_device_pending(
        self, conn: Any, device_id: str, pending_fingerprint: str
    ) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='pending_approval', "
                "pending_fingerprint=%s WHERE id=%s",
                (pending_fingerprint, device_id),
            )

    def revoke_device(
        self, conn: Any, device_id: str, *, reason: str
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='revoked', revoked_at=%s, "
                "revoked_reason=%s WHERE id=%s",
                (now, reason[:255], device_id),
            )
            cur.execute(
                "UPDATE licence_codes SET status='revoked', revoked_at=%s "
                "WHERE device_id=%s AND status='used'",
                (now, device_id),
            )

    def approve_device(self, conn: Any, device_id: str) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='active', "
                "device_fingerprint=COALESCE(pending_fingerprint, "
                "device_fingerprint), pending_fingerprint=NULL, last_seen_at=%s "
                "WHERE id=%s",
                (now, device_id),
            )

    def release_device(self, conn: Any, device_id: str) -> None:
        """A removed phone that the administrator lets pair again."""
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_devices SET status='released' WHERE id=%s",
                (device_id,),
            )

    # ------------------------------------------------------------- sessions
    def create_session(
        self,
        conn: Any,
        *,
        session_id: str,
        licence_id: str,
        device_id: str,
        digest: str,
        expires_at: datetime,
    ) -> None:
        now = db._to_naive_utc(db.now_utc())
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licence_sessions "
                "(id, licence_id, device_id, refresh_hash, status, created_at, "
                " expires_at, last_used_at) VALUES (%s,%s,%s,%s,'active',%s,%s,%s)",
                (
                    session_id,
                    licence_id,
                    device_id,
                    digest,
                    now,
                    db._to_naive_utc(expires_at),
                    now,
                ),
            )

    def find_session(
        self, conn: Any, digest: str, *, for_update: bool = False
    ) -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licence_sessions WHERE refresh_hash=%s"
                + (" FOR UPDATE" if for_update else ""),
                (digest,),
            )
            return cur.fetchone()

    def revoke_session(self, conn: Any, session_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_sessions SET status='revoked', revoked_at=%s "
                "WHERE id=%s",
                (db._to_naive_utc(db.now_utc()), session_id),
            )

    def revoke_sessions_for_device(self, conn: Any, device_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_sessions SET status='revoked', revoked_at=%s "
                "WHERE device_id=%s AND status='active'",
                (db._to_naive_utc(db.now_utc()), device_id),
            )

    def revoke_sessions_for_licence(self, conn: Any, licence_id: str) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_sessions SET status='revoked', revoked_at=%s "
                "WHERE licence_id=%s AND status='active'",
                (db._to_naive_utc(db.now_utc()), licence_id),
            )

    # ---------------------------------------------------------------- events
    def add_event(
        self,
        conn: Any,
        *,
        event: str,
        licence_id: str | None = None,
        device_id: str | None = None,
        actor: str = "system",
        ip: str = "",
        detail: str = "",
    ) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO licence_events "
                "(event, licence_id, device_id, actor, ip, detail, created_at) "
                "VALUES (%s,%s,%s,%s,%s,%s,%s)",
                (
                    event[:48],
                    licence_id,
                    device_id,
                    actor[:191],
                    ip[:64],
                    detail[:512],
                    db._to_naive_utc(db.now_utc()),
                ),
            )

    def list_events(
        self, conn: Any, *, licence_id: str | None = None, limit: int = 100
    ) -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            if licence_id:
                cur.execute(
                    "SELECT * FROM licence_events WHERE licence_id=%s "
                    "ORDER BY id DESC LIMIT %s",
                    (licence_id, max(1, min(limit, 500))),
                )
            else:
                cur.execute(
                    "SELECT * FROM licence_events ORDER BY id DESC LIMIT %s",
                    (max(1, min(limit, 500)),),
                )
            return list(cur.fetchall())

    # ------------------------------------------------------------------- jti
    def record_jti(
        self,
        conn: Any,
        *,
        jti: str,
        licence_id: str,
        device_id: str | None,
        issued_at: datetime,
        expires_at: datetime,
    ) -> None:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT IGNORE INTO licence_token_jti "
                "(jti, licence_id, device_id, issued_at, expires_at, used_at) "
                "VALUES (%s,%s,%s,%s,%s,NULL)",
                (
                    jti,
                    licence_id,
                    device_id,
                    db._to_naive_utc(issued_at),
                    db._to_naive_utc(expires_at),
                ),
            )

    def use_jti(self, conn: Any, jti: str) -> bool:
        """Mark a jti as seen once. False means a replay."""
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licence_token_jti SET used_at=%s "
                "WHERE jti=%s AND used_at IS NULL",
                (db._to_naive_utc(db.now_utc()), jti),
            )
            return cur.rowcount == 1
