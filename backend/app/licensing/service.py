from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any

from app import db
from app.licence_registry import DEFAULT_GRACE_DAYS, PLANS
from app.licensing import errors as E
from app.licensing.codes import (
    AttemptLimiter,
    code_hash,
    normalize_code,
    unique_codes,
)
from app.licensing.errors import LicenceFailure
from app.licensing.store import LicenceStore, new_id
from app.licensing.tokens import (
    IssuedToken,
    TokenSigner,
    iso,
    new_refresh_token,
    refresh_hash,
)
from app.settings import settings

REFRESH_TTL = timedelta(days=90)
# A QR code shown on a computer is good for this long, and only once.
PAIRING_TTL = timedelta(minutes=10)
# Phones do not hold a seat, but each paid computer may bring a few with it.
PHONES_PER_SEAT = 3

log = logging.getLogger("licensing")


def _aware(value: datetime | None) -> datetime | None:
    return db._aware(value)


class LicenceService:
    def __init__(
        self,
        *,
        store: LicenceStore | None = None,
        signer: TokenSigner | None = None,
        clock=None,
        limiter: AttemptLimiter | None = None,
    ) -> None:
        self.store = store or LicenceStore()
        self._signer = signer
        self._clock = clock or db.now_utc
        self.limiter = limiter or AttemptLimiter(
            limit=settings.licence_activation_max_attempts,
            window_seconds=settings.licence_activation_window_seconds,
        )

    @property
    def signer(self) -> TokenSigner:
        if self._signer is None:
            self._signer = TokenSigner()
        return self._signer

    def now(self) -> datetime:
        value = self._clock()
        return value.astimezone(timezone.utc) if value.tzinfo else value.replace(
            tzinfo=timezone.utc
        )

    # ---------------------------------------------------------------- admin
    def issue(
        self,
        *,
        school_code: str,
        school_name: str,
        plan: str,
        seats: int,
        issued_to: str = "",
        notes: str = "",
        valid_from: datetime | None = None,
        valid_until: datetime | None = None,
        duration_days: int | None = None,
        duration_seconds: int | None = None,
        actor: str = "admin",
        ip: str = "",
    ) -> dict[str, Any]:
        school_code = (school_code or "").strip()
        school_name = (school_name or "").strip()
        if not school_code or not school_name:
            raise LicenceFailure(E.INVALID_CODE, "School code and name are required.")
        plan = plan if plan in PLANS else "standard"
        seats = int(seats)
        if seats < 1 or seats > 500:
            raise LicenceFailure(E.SERVER_ERROR, "Seats must be between 1 and 500.")

        now = self.now()
        issued_at = valid_from or now
        if issued_at.tzinfo is None:
            issued_at = issued_at.replace(tzinfo=timezone.utc)
        if valid_until is not None:
            expires_at = valid_until
        elif duration_seconds is not None:
            # Demo terms (seconds/minutes) cannot be expressed in whole days.
            expires_at = issued_at + timedelta(seconds=max(1, int(duration_seconds)))
        elif duration_days is not None:
            expires_at = issued_at + timedelta(days=max(1, int(duration_days)))
        else:
            expires_at = issued_at + timedelta(days=365)
        if expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if not expires_at > issued_at:
            raise LicenceFailure(
                E.SERVER_ERROR, "The expiry date must be after the start date."
            )

        licence_id = f"KON-{new_id().replace('-', '')[:10].upper()}"
        code_ids = [new_id() for _ in range(seats)]
        with db.transaction() as conn:
            existing = self._existing_code_hashes(conn)
            plain_codes = unique_codes(seats, existing=existing)
            self.store.insert_licence(
                conn,
                licence_id=licence_id,
                school_code=school_code,
                school_name=school_name,
                plan=plan,
                seats=seats,
                issued_at=issued_at,
                expires_at=expires_at,
                issued_to=issued_to,
                notes=notes,
                features=PLANS[plan],
            )
            self.store.insert_codes(
                conn,
                licence_id,
                [
                    (code_id, code_hash(code), seat_no)
                    for seat_no, (code_id, code) in enumerate(
                        zip(code_ids, plain_codes), start=1
                    )
                ],
            )
            self.store.add_event(
                conn,
                event="licence_issued",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=f"{seats} seat(s), {plan}, until {iso(expires_at)}",
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return {
                "licence": self._licence_json(conn, row),
                "codes": [
                    {"code": code, "codeId": code_id, "seatNo": seat_no}
                    for seat_no, (code_id, code) in enumerate(
                        zip(code_ids, plain_codes), start=1
                    )
                ],
            }

    def _existing_code_hashes(self, conn: Any) -> set[str]:
        with conn.cursor() as cur:
            cur.execute("SELECT code_hash FROM licence_codes")
            return {row["code_hash"] for row in cur.fetchall()}

    def list_licences(self, *, limit: int = 200) -> list[dict[str, Any]]:
        with db.connection() as conn:
            rows = self.store.list_licences(conn, limit=limit)
            return [self._licence_json(conn, row) for row in rows]

    def get_licence(self, licence_id: str) -> dict[str, Any]:
        with db.connection() as conn:
            row = self.store.get_licence(conn, licence_id)
            if row is None:
                raise LicenceFailure(E.NOT_FOUND, "Licence not found.", 404)
            return self._licence_json(conn, row)

    def events(self, *, licence_id: str | None = None, limit: int = 100) -> list[dict[str, Any]]:
        with db.connection() as conn:
            rows = self.store.list_events(conn, licence_id=licence_id, limit=limit)
            return [
                {
                    "id": row["id"],
                    "event": row["event"],
                    "licenceId": row["licence_id"],
                    "deviceId": row["device_id"],
                    "actor": row["actor"],
                    "ip": row["ip"],
                    "detail": row["detail"],
                    "createdAt": iso(_aware(row["created_at"]) or self.now()),
                }
                for row in rows
            ]

    def revoke_licence(self, licence_id: str, *, reason: str, actor: str, ip: str = "") -> dict[str, Any]:
        with db.transaction() as conn:
            row = self._require_licence(conn, licence_id, for_update=True)
            self.store.update_licence_status(
                conn, licence_id, status="revoked", reason=reason
            )
            self.store.revoke_sessions_for_licence(conn, licence_id)
            self.store.add_event(
                conn,
                event="licence_revoked",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=reason,
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def suspend_licence(self, licence_id: str, *, reason: str, actor: str, ip: str = "") -> dict[str, Any]:
        with db.transaction() as conn:
            row = self._require_licence(conn, licence_id, for_update=True)
            if row["status"] == "revoked":
                raise LicenceFailure(E.LICENCE_REVOKED, "This licence is revoked.", 409)
            self.store.update_licence_status(
                conn, licence_id, status="suspended", reason=reason, suspended=True
            )
            self.store.revoke_sessions_for_licence(conn, licence_id)
            self.store.add_event(
                conn,
                event="licence_suspended",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=reason,
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def resume_licence(self, licence_id: str, *, actor: str, ip: str = "") -> dict[str, Any]:
        with db.transaction() as conn:
            row = self._require_licence(conn, licence_id, for_update=True)
            if row["status"] == "revoked":
                raise LicenceFailure(E.LICENCE_REVOKED, "This licence is revoked.", 409)
            self.store.update_licence_status(conn, licence_id, status="active")
            self.store.add_event(
                conn,
                event="licence_resumed",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def extend_licence(
        self,
        licence_id: str,
        *,
        expires_at: datetime | None = None,
        days: int | None = None,
        actor: str,
        ip: str = "",
    ) -> dict[str, Any]:
        """Moves the licence's end date.

        With [days], the days are added to what is left: a licence that still
        runs keeps its remaining time, one that has already ended restarts
        from today. [expires_at] sets an exact date instead.
        """
        if expires_at is None and days is None:
            raise LicenceFailure(E.SERVER_ERROR, "Say how many days to add.")
        if days is not None and (int(days) < 1 or int(days) > 36500):
            raise LicenceFailure(E.SERVER_ERROR, "Add between 1 and 36500 days.")
        if expires_at is not None and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        with db.transaction() as conn:
            row = self._require_licence(conn, licence_id, for_update=True)
            if row["status"] == "revoked":
                raise LicenceFailure(E.LICENCE_REVOKED, "This licence is revoked.", 409)
            if days is not None:
                current = _aware(row["expires_at"])
                now = self.now()
                base = current if current and current > now else now
                expires_at = base + timedelta(days=int(days))
            if expires_at <= _aware(row["issued_at"]):
                raise LicenceFailure(
                    E.SERVER_ERROR, "The new expiry must be after the start date."
                )
            self.store.extend_licence(conn, licence_id, expires_at)
            self.store.add_event(
                conn,
                event="licence_extended",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=f"until {iso(expires_at)}",
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def set_seats(
        self, licence_id: str, seats: int, *, actor: str, ip: str = ""
    ) -> dict[str, Any]:
        """Changes how many computers the licence covers.

        More seats mint new single-use codes, returned here once (they are
        stored hashed). Fewer seats take back unused codes, never a seat a
        computer is using: revoke a device first to go below that.
        """
        seats = int(seats)
        if seats < 1 or seats > 500:
            raise LicenceFailure(E.SERVER_ERROR, "Seats must be between 1 and 500.")
        with db.transaction() as conn:
            row = self._require_licence(conn, licence_id, for_update=True)
            if row["status"] == "revoked":
                raise LicenceFailure(E.LICENCE_REVOKED, "This licence is revoked.", 409)
            in_use = self.store.count_active_devices(conn, licence_id)
            if seats < in_use:
                raise LicenceFailure(
                    E.SERVER_ERROR,
                    f"{in_use} computers are using this licence. Revoke devices "
                    "before going below that.",
                    409,
                )
            codes = [c for c in self.store.list_codes(conn, licence_id) if c["status"] != "revoked"]
            new_codes: list[dict[str, Any]] = []
            if len(codes) < seats:
                taken = {int(c["seat_no"]) for c in codes}
                seat_numbers = [n for n in range(1, 1000) if n not in taken][: seats - len(codes)]
                plain = unique_codes(len(seat_numbers), existing=self._existing_code_hashes(conn))
                rows = [(new_id(), code_hash(code), n) for code, n in zip(plain, seat_numbers)]
                self.store.insert_codes(conn, licence_id, rows)
                new_codes = [
                    {"code": code, "codeId": row_id, "seatNo": n}
                    for code, (row_id, _, n) in zip(plain, rows)
                ]
            elif len(codes) > seats:
                # Take back unused codes from the highest seat down.
                unused = sorted(
                    (c for c in codes if c["status"] == "active" and not c["device_id"]),
                    key=lambda c: -int(c["seat_no"]),
                )
                for code in unused[: len(codes) - seats]:
                    self.store.revoke_code(conn, code["id"])
            self.store.set_licence_seats(conn, licence_id, seats)
            self.store.add_event(
                conn,
                event="licence_seats_changed",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=f"{int(row['seats'])} -> {seats} seat(s)",
            )
            updated = self.store.get_licence(conn, licence_id)
            assert updated is not None
            return {"licence": self._licence_json(conn, updated), "newCodes": new_codes}

    def code_for_device(
        self,
        conn: Any,
        licence_id: str,
        fingerprint: str,
        *,
        actor: str,
        install_id: str = "",
        had_session: object = None,
    ) -> str | None:
        """A fresh activation code for a paying computer, or None.

        None means the computer still holds its seat and already has the
        licence locally. A reinstall (same hardware, new install id) or a
        payment made after the local licence was removed has no valid session,
        so its old binding is released and the same seat gets a new code.
        """
        # MySQL hands a TINYINT back as an int, not a Python bool.
        held: bool | None = None
        if had_session is not None:
            held = bool(int(had_session))
        device = None
        if fingerprint:
            device = self.store.find_device_by_fingerprint(
                conn, licence_id, fingerprint
            )
        if device:
            if device["status"] == "active":
                same_install = bool(install_id) and (
                    (device.get("install_id") or "") == install_id
                )
                # had_session is NULL for payments recorded before this was
                # stored; those keep the old, conservative behaviour unless the
                # install id proves the app was reinstalled.
                still_holds = held is not False and (same_install or not install_id)
                if still_holds:
                    return None
                self.store.revoke_sessions_for_device(conn, device["id"])
                self.store.revoke_device(
                    conn,
                    device["id"],
                    reason="Reactivated by a paid computer",
                )
            else:
                # Deactivated on this machine: its seat was freed, so reuse it
                # instead of leaving the licence short of a computer.
                self.store.revoke_sessions_for_device(conn, device["id"])
            codes = self.store.list_codes(conn, licence_id)
            seat = next(
                (c for c in codes if c["id"] == device.get("seat_id")),
                None,
            )
            # Only reuse this machine's old seat if it was not already given
            # to a different computer in the meantime.
            if seat is not None and not any(
                c["seat_no"] == seat["seat_no"]
                and c["id"] != seat["id"]
                and c["status"] in ("active", "used")
                for c in codes
            ):
                return self._reissue_seat(
                    conn,
                    licence_id,
                    seat,
                    actor=actor,
                    detail="reinstalled or deactivated computer",
                )
        free = [
            c
            for c in self.store.list_codes(conn, licence_id)
            if c["status"] == "active" and not c["device_id"]
        ]
        if free:
            seat = min(free, key=lambda c: int(c["seat_no"]))
            return self._reissue_seat(
                conn, licence_id, seat, actor=actor, detail="paying computer"
            )
        freed = self.store.revoked_device_code(conn, licence_id)
        if freed:
            return self._reissue_seat(
                conn,
                licence_id,
                freed,
                actor=actor,
                detail="paying computer on a freed seat",
            )
        return None

    def _reissue_seat(
        self,
        conn: Any,
        licence_id: str,
        seat: dict[str, Any],
        *,
        actor: str,
        detail: str,
    ) -> str:
        self.store.revoke_code(conn, seat["id"])
        plain = unique_codes(1, existing=self._existing_code_hashes(conn))[0]
        self.store.insert_codes(
            conn,
            licence_id,
            [(new_id(), code_hash(plain), int(seat["seat_no"]))],
            replaces=seat["id"],
        )
        self.store.add_event(
            conn,
            event="code_reissued",
            licence_id=licence_id,
            actor=actor,
            detail=f"seat {seat['seat_no']} for a {detail}",
        )
        return plain

    def revoke_device(
        self, licence_id: str, device_id: str, *, reason: str, actor: str, ip: str = ""
    ) -> dict[str, Any]:
        with db.transaction() as conn:
            self._require_licence(conn, licence_id, for_update=True)
            device = self.store.get_device(conn, device_id, for_update=True)
            if device is None or device["licence_id"] != licence_id:
                raise LicenceFailure(E.NOT_FOUND, "Device not found.", 404)
            self.store.revoke_device(conn, device_id, reason=reason)
            self.store.revoke_sessions_for_device(conn, device_id)
            self.store.add_event(
                conn,
                event="device_revoked",
                licence_id=licence_id,
                device_id=device_id,
                actor=actor,
                ip=ip,
                detail=reason,
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def approve_device(
        self, licence_id: str, device_id: str, *, actor: str, ip: str = ""
    ) -> dict[str, Any]:
        with db.transaction() as conn:
            self._require_licence(conn, licence_id, for_update=True)
            device = self.store.get_device(conn, device_id, for_update=True)
            if device is None or device["licence_id"] != licence_id:
                raise LicenceFailure(E.NOT_FOUND, "Device not found.", 404)
            if device["status"] == "revoked" and device.get("kind") == "phone":
                # A removed phone may be paired again from a computer's QR.
                self.store.release_device(conn, device_id)
                self.store.add_event(
                    conn,
                    event="phone_released",
                    licence_id=licence_id,
                    device_id=device_id,
                    actor=actor,
                    ip=ip,
                    detail="Phone allowed to pair again",
                )
                row = self.store.get_licence(conn, licence_id)
                assert row is not None
                return self._licence_json(conn, row)
            if device["status"] == "revoked":
                raise LicenceFailure(
                    E.DEVICE_REVOKED,
                    "This device is revoked. Reissue a code instead.",
                    409,
                )
            self.store.approve_device(conn, device_id)
            self.store.add_event(
                conn,
                event="device_approved",
                licence_id=licence_id,
                device_id=device_id,
                actor=actor,
                ip=ip,
                detail="Hardware change approved",
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    def reissue_code(
        self, licence_id: str, code_id: str, *, actor: str, ip: str = ""
    ) -> dict[str, Any]:
        with db.transaction() as conn:
            self._require_licence(conn, licence_id, for_update=True)
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT * FROM licence_codes WHERE id=%s FOR UPDATE", (code_id,)
                )
                code = cur.fetchone()
            if code is None or code["licence_id"] != licence_id:
                raise LicenceFailure(E.NOT_FOUND, "Code not found.", 404)
            if code["device_id"]:
                self.store.revoke_device(
                    conn, code["device_id"], reason="Activation code reissued"
                )
                self.store.revoke_sessions_for_device(conn, code["device_id"])
            self.store.revoke_code(conn, code_id)
            existing = self._existing_code_hashes(conn)
            plain = unique_codes(1, existing=existing)[0]
            new_code_id = new_id()
            self.store.insert_codes(
                conn,
                licence_id,
                [(new_code_id, code_hash(plain), int(code["seat_no"]))],
                replaces=code_id,
            )
            self.store.add_event(
                conn,
                event="code_reissued",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=f"seat {code['seat_no']}",
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return {
                "code": plain,
                "codeId": new_code_id,
                "seatNo": int(code["seat_no"]),
                "licence": self._licence_json(conn, row),
            }

    def revoke_code(
        self, licence_id: str, code_id: str, *, actor: str, ip: str = ""
    ) -> dict[str, Any]:
        with db.transaction() as conn:
            self._require_licence(conn, licence_id, for_update=True)
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT * FROM licence_codes WHERE id=%s FOR UPDATE", (code_id,)
                )
                code = cur.fetchone()
            if code is None or code["licence_id"] != licence_id:
                raise LicenceFailure(E.NOT_FOUND, "Code not found.", 404)
            if code["device_id"]:
                self.store.revoke_device(
                    conn, code["device_id"], reason="Activation code revoked"
                )
                self.store.revoke_sessions_for_device(conn, code["device_id"])
            self.store.revoke_code(conn, code_id)
            self.store.add_event(
                conn,
                event="code_revoked",
                licence_id=licence_id,
                actor=actor,
                ip=ip,
                detail=f"seat {code['seat_no']}",
            )
            row = self.store.get_licence(conn, licence_id)
            assert row is not None
            return self._licence_json(conn, row)

    # ------------------------------------------------------------ activation
    def activate(
        self,
        *,
        code: str,
        fingerprint: str,
        machine_id: str = "",
        device_name: str = "",
        install_id: str = "",
        app_version: str = "",
        ip: str = "",
    ) -> dict[str, Any]:
        fingerprint = (fingerprint or machine_id or "").strip()
        if not fingerprint:
            raise LicenceFailure(
                E.MALFORMED_CODE, "This installation could not be identified."
            )
        ip_key = f"ip:{ip or 'unknown'}"
        try:
            normalized = normalize_code(code)
        except LicenceFailure:
            self.limiter.fail(ip_key)
            raise
        digest = code_hash(normalized)
        code_key = f"code:{digest[:16]}"
        self.limiter.check(ip_key, code_key)

        try:
            with db.transaction() as conn:
                row = self.store.find_code(conn, digest, for_update=True)
                if row is None:
                    self.limiter.fail(ip_key, code_key)
                    self.store.add_event(
                        conn,
                        event="activation_refused",
                        actor="app",
                        ip=ip,
                        detail="unknown code",
                    )
                    raise LicenceFailure(
                        E.INVALID_CODE,
                        "That code was not recognised. Check it and try again.",
                    )
                licence = self._require_licence(
                    conn, row["licence_id"], for_update=True
                )
                now = self.now()
                state = self._state(licence, now)
                if licence["status"] == "revoked" or state == "revoked":
                    raise LicenceFailure(
                        E.LICENCE_REVOKED, "This licence has been revoked.", 403
                    )
                if licence["status"] == "suspended" or state == "suspended":
                    raise LicenceFailure(
                        E.LICENCE_SUSPENDED, "This licence is suspended.", 403
                    )
                if _aware(licence["issued_at"]) and now < _aware(licence["issued_at"]):
                    raise LicenceFailure(
                        E.LICENCE_NOT_YET_VALID,
                        "This licence is not valid yet.",
                        403,
                    )
                if now > _aware(licence["expires_at"]):
                    raise LicenceFailure(
                        E.LICENCE_EXPIRED,
                        "This licence has expired. Ask for a renewal.",
                        403,
                    )

                if row["status"] == "revoked":
                    raise LicenceFailure(
                        E.CODE_REVOKED, "That code has been cancelled.", 403
                    )

                existing = self.store.find_device_by_fingerprint(
                    conn, licence["licence_id"], fingerprint, for_update=True
                )

                if row["status"] == "used":
                    if row["device_fingerprint"] == fingerprint and existing:
                        if existing["status"] == "revoked":
                            raise LicenceFailure(
                                E.DEVICE_REVOKED,
                                "This device was revoked. Ask for a new code.",
                                403,
                            )
                        device = existing
                        seat_id = row["id"]
                        return self._activation_success(
                            conn,
                            licence,
                            device,
                            seat_id,
                            fingerprint,
                            app_version,
                            ip,
                            code_key,
                            idempotent=True,
                        )
                    raise LicenceFailure(
                        E.CODE_USED,
                        "That code has already been used on another computer.",
                        409,
                    )

                if existing and existing["status"] == "active":
                    raise LicenceFailure(
                        E.DEVICE_ALREADY_ACTIVATED,
                        "This computer already has an active seat. Use its existing "
                        "code, or ask the supplier to reissue one.",
                        409,
                    )
                if existing and existing["status"] == "pending_approval":
                    raise LicenceFailure(
                        E.DEVICE_PENDING_APPROVAL,
                        "This computer is waiting for the supplier to approve a "
                        "hardware change.",
                        403,
                    )

                used = self.store.count_active_devices(conn, licence["licence_id"])
                if existing is None and used >= int(licence["seats"]):
                    raise LicenceFailure(
                        E.SEAT_LIMIT_REACHED,
                        "All seats on this licence are in use. Ask the supplier "
                        "to revoke an old device or add a seat.",
                        409,
                    )

                device_id = new_id()
                if existing is None:
                    self.store.insert_device(
                        conn,
                        device_id=device_id,
                        licence_id=licence["licence_id"],
                        seat_id=row["id"],
                        fingerprint=fingerprint,
                        machine_id=(machine_id or fingerprint),
                        device_name=device_name,
                        install_id=install_id,
                        app_version=app_version,
                    )
                else:
                    device_id = existing["id"]
                    self.store.activate_existing_device(
                        conn,
                        device_id,
                        seat_id=row["id"],
                        fingerprint=fingerprint,
                        machine_id=(machine_id or fingerprint),
                        device_name=device_name,
                        install_id=install_id,
                        app_version=app_version,
                    )
                self.store.claim_code(
                    conn,
                    row["id"],
                    device_id=device_id,
                    fingerprint=fingerprint,
                    device_name=device_name,
                )
                device = self.store.get_device(conn, device_id)
                assert device is not None
                return self._activation_success(
                    conn,
                    licence,
                    device,
                    row["id"],
                    fingerprint,
                    app_version,
                    ip,
                    code_key,
                )
        except LicenceFailure as exc:
            self._audit_refusal("activation_refused", exc.code, ip)
            raise
        except Exception:
            # The app only sees a generic `server_error`, so record the real
            # cause (an unloadable signing key, a database fault, ...) here.
            log.exception("Activation failed unexpectedly (ip=%s)", ip or "-")
            self.limiter.fail(ip_key, code_key)
            raise LicenceFailure(
                E.SERVER_ERROR, "The activation could not be completed.", 500
            )

    def _activation_success(
        self,
        conn: Any,
        licence: dict[str, Any],
        device: dict[str, Any],
        seat_id: str,
        fingerprint: str,
        app_version: str,
        ip: str,
        code_key: str,
        *,
        idempotent: bool = False,
    ) -> dict[str, Any]:
        self.limiter.reset(f"ip:{ip or 'unknown'}", code_key)
        self.store.revoke_sessions_for_device(conn, device["id"])
        refresh, digest = new_refresh_token()
        now = self.now()
        self.store.create_session(
            conn,
            session_id=new_id(),
            licence_id=licence["licence_id"],
            device_id=device["id"],
            digest=digest,
            expires_at=now + REFRESH_TTL,
        )
        self.store.touch_device(
            conn, device["id"], app_version=app_version, fingerprint=fingerprint
        )
        self.store.touch_code_for_device(conn, device["id"])
        self.store.add_event(
            conn,
            event="device_activated",
            licence_id=licence["licence_id"],
            device_id=device["id"],
            actor="app",
            ip=ip,
            detail="re-activation" if idempotent else "new seat",
        )
        token = self._token_for(
            conn, licence, device, seat_id, fingerprint, app_version
        )
        seats_used = self.store.count_active_devices(conn, licence["licence_id"])
        return self._session_json(licence, token, refresh, seats_used)

    # ---------------------------------------------------------- phone pairing
    def start_pairing(
        self,
        *,
        refresh_token: str,
        fingerprint: str,
        machine_id: str = "",
        ip: str = "",
    ) -> dict[str, Any]:
        """A one-time QR token an activated computer shows to a phone.

        The computer proves itself with its own live session; the token carries
        no licence data and is useless once scanned or after [PAIRING_TTL].
        """
        fingerprint = (fingerprint or machine_id or "").strip()
        digest = refresh_hash(refresh_token)
        with db.transaction() as conn:
            session = self.store.find_session(conn, digest)
            if session is None or session["status"] != "active":
                raise LicenceFailure(
                    E.INVALID_REFRESH,
                    "This computer's activation is no longer valid. Activate it "
                    "again first.",
                    401,
                )
            now = self.now()
            if _aware(session["expires_at"]) and now > _aware(session["expires_at"]):
                raise LicenceFailure(
                    E.INVALID_REFRESH,
                    "This computer's activation has expired. Activate it again.",
                    401,
                )
            licence = self._require_licence(conn, session["licence_id"])
            device = self.store.get_device(conn, session["device_id"])
            if (
                device is None
                or device["status"] != "active"
                or device["device_fingerprint"] != fingerprint
            ):
                raise LicenceFailure(
                    E.DEVICE_REVOKED,
                    "This computer is not an active device on the licence.",
                    403,
                )
            if (device.get("kind") or "computer") == "phone":
                raise LicenceFailure(
                    E.NOT_A_COMPUTER,
                    "Only a computer can add a phone. Scan the code shown on "
                    "the school's computer.",
                    403,
                )
            self._require_usable(licence, now)

            raw, token_digest = new_refresh_token()
            expires = now + PAIRING_TTL
            self.store.create_pairing(
                conn,
                pairing_id=new_id(),
                licence_id=licence["licence_id"],
                device_id=device["id"],
                digest=token_digest,
                expires_at=expires,
            )
            self.store.add_event(
                conn,
                event="phone_pairing_started",
                licence_id=licence["licence_id"],
                device_id=device["id"],
                actor="app",
                ip=ip,
                detail=f"QR code shown on {device['device_name'] or 'a computer'}",
            )
            return {
                "accepted": True,
                "pairToken": raw,
                "expiresAt": iso(expires),
                "schoolCode": licence["school_code"],
                "schoolName": licence["school_name"],
                "phonesUsed": self.store.count_active_phones(
                    conn, licence["licence_id"]
                ),
                "phonesAllowed": self._phones_allowed(licence),
            }

    def redeem_pairing(
        self,
        *,
        pair_token: str,
        fingerprint: str,
        machine_id: str = "",
        device_name: str = "",
        install_id: str = "",
        app_version: str = "",
        ip: str = "",
    ) -> dict[str, Any]:
        """Activates a phone from a scanned QR token, on the computer's licence."""
        fingerprint = (fingerprint or machine_id or "").strip()
        if not fingerprint:
            raise LicenceFailure(
                E.MALFORMED_CODE, "This phone could not be identified."
            )
        ip_key = f"ip:{ip or 'unknown'}"
        self.limiter.check(ip_key)
        try:
            digest = refresh_hash((pair_token or "").strip())
        except UnicodeEncodeError:
            self.limiter.fail(ip_key)
            raise LicenceFailure(E.PAIRING_INVALID, "That is not a Kontaa code.")
        try:
            with db.transaction() as conn:
                pairing = self.store.find_pairing(conn, digest, for_update=True)
                if pairing is None:
                    self.limiter.fail(ip_key)
                    raise LicenceFailure(
                        E.PAIRING_INVALID,
                        "That QR code was not recognised. Show a new one on the "
                        "computer and scan it again.",
                    )
                now = self.now()
                if pairing["used_at"] is not None:
                    raise LicenceFailure(
                        E.PAIRING_INVALID,
                        "That QR code has already been used. Show a new one on "
                        "the computer.",
                        409,
                    )
                if now > _aware(pairing["expires_at"]):
                    raise LicenceFailure(
                        E.PAIRING_EXPIRED,
                        "That QR code has expired. Show a new one on the "
                        "computer.",
                        410,
                    )
                licence = self._require_licence(
                    conn, pairing["licence_id"], for_update=True
                )
                self._require_usable(licence, now)
                computer = self.store.get_device(conn, pairing["device_id"])
                if computer is None or computer["status"] != "active":
                    raise LicenceFailure(
                        E.DEVICE_REVOKED,
                        "The computer that showed this code is no longer "
                        "active on the licence.",
                        403,
                    )

                existing = self.store.find_device_by_fingerprint(
                    conn, licence["licence_id"], fingerprint, for_update=True
                )
                if existing and (existing.get("kind") or "computer") != "phone":
                    if existing["status"] == "active":
                        raise LicenceFailure(
                            E.DEVICE_ALREADY_ACTIVATED,
                            "This device already holds a seat on the licence.",
                            409,
                        )
                if existing and existing["status"] == "revoked":
                    # Removed by the administrator: only they can let it back
                    # ("Allow again" on the admin panel releases it).
                    raise LicenceFailure(
                        E.DEVICE_REVOKED,
                        "This phone was removed from the licence by the "
                        "administrator.",
                        403,
                    )
                already_active = bool(
                    existing
                    and existing["status"] == "active"
                    and (existing.get("kind") or "") == "phone"
                )
                if not already_active:
                    used = self.store.count_active_phones(conn, licence["licence_id"])
                    allowed = self._phones_allowed(licence)
                    if used >= allowed:
                        raise LicenceFailure(
                            E.PHONE_LIMIT_REACHED,
                            f"This licence already has {used} phone(s), the most "
                            "it allows. Ask the administrator to remove one.",
                            409,
                        )

                if existing is None:
                    device_id = new_id()
                    self.store.insert_phone(
                        conn,
                        device_id=device_id,
                        licence_id=licence["licence_id"],
                        paired_by=computer["id"],
                        fingerprint=fingerprint,
                        machine_id=(machine_id or fingerprint),
                        device_name=device_name,
                        install_id=install_id,
                        app_version=app_version,
                    )
                else:
                    device_id = existing["id"]
                    self.store.reactivate_phone(
                        conn,
                        device_id,
                        paired_by=computer["id"],
                        device_name=device_name,
                        install_id=install_id,
                        app_version=app_version,
                    )
                self.store.use_pairing(conn, pairing["id"], device_id)
                self.store.add_event(
                    conn,
                    event="phone_paired",
                    licence_id=licence["licence_id"],
                    device_id=device_id,
                    actor="app",
                    ip=ip,
                    detail=(
                        f"{device_name or 'A phone'} paired from "
                        f"{computer['device_name'] or 'a computer'}"
                    ),
                )
                device = self.store.get_device(conn, device_id)
                assert device is not None
                return self._activation_success(
                    conn,
                    licence,
                    device,
                    "",
                    fingerprint,
                    app_version,
                    ip,
                    "",
                    idempotent=already_active,
                )
        except LicenceFailure as exc:
            self._audit_refusal("phone_pairing_refused", exc.code, ip)
            raise

    def _phones_allowed(self, licence: dict[str, Any]) -> int:
        return max(1, int(licence["seats"])) * PHONES_PER_SEAT

    def _require_usable(self, licence: dict[str, Any], now: datetime) -> None:
        state = self._state(licence, now)
        if licence["status"] == "revoked" or state == "revoked":
            raise LicenceFailure(E.LICENCE_REVOKED, "This licence has been revoked.", 403)
        if licence["status"] == "suspended" or state == "suspended":
            raise LicenceFailure(E.LICENCE_SUSPENDED, "This licence is suspended.", 403)
        if state == "expired" or now > _aware(licence["expires_at"]):
            raise LicenceFailure(
                E.LICENCE_EXPIRED, "This licence has expired. Renew it first.", 403
            )

    # ------------------------------------------------------------- heartbeat
    def heartbeat(
        self,
        *,
        refresh_token: str,
        fingerprint: str,
        machine_id: str = "",
        app_version: str = "",
        ip: str = "",
    ) -> dict[str, Any]:
        fingerprint = (fingerprint or machine_id or "").strip()
        digest = refresh_hash(refresh_token)
        try:
            with db.transaction() as conn:
                return self._heartbeat_tx(
                    conn,
                    digest=digest,
                    fingerprint=fingerprint,
                    app_version=app_version,
                    ip=ip,
                )
        except LicenceFailure as exc:
            self._persist_heartbeat_refusal(exc, ip)
            self._audit_refusal("heartbeat_refused", exc.code, ip)
            raise

    def _heartbeat_tx(
        self,
        conn: Any,
        *,
        digest: str,
        fingerprint: str,
        app_version: str,
        ip: str,
    ) -> dict[str, Any]:
        session = self.store.find_session(conn, digest, for_update=True)
        if session is None or session["status"] != "active":
            raise LicenceFailure(
                E.INVALID_REFRESH,
                "This activation is no longer valid. Enter your code again.",
                401,
            )
        now = self.now()
        if _aware(session["expires_at"]) and now > _aware(session["expires_at"]):
            raise LicenceFailure(
                E.INVALID_REFRESH,
                "This activation has expired. Enter your code again.",
                401,
                {"session_id": session["id"]},
            )

        licence = self._require_licence(conn, session["licence_id"], for_update=True)
        device = self.store.get_device(conn, session["device_id"], for_update=True)
        if device is None:
            raise LicenceFailure(E.DEVICE_REVOKED, "This device is unknown.", 403)

        if not fingerprint:
            raise LicenceFailure(
                E.DEVICE_MISMATCH, "This installation could not be identified."
            )
        if device["device_fingerprint"] != fingerprint:
            raise LicenceFailure(
                E.DEVICE_MISMATCH,
                "This computer's hardware has changed. Ask the supplier to "
                "approve it on the admin panel.",
                403,
                {
                    "device_id": device["id"],
                    "licence_id": licence["licence_id"],
                    "fingerprint": fingerprint,
                },
            )
        if device["status"] == "revoked":
            raise LicenceFailure(
                E.DEVICE_REVOKED,
                "This device has been revoked. Ask the supplier for a new code.",
                403,
                {"session_id": session["id"]},
            )
        if device["status"] == "pending_approval":
            raise LicenceFailure(
                E.DEVICE_PENDING_APPROVAL,
                "This device is waiting for the supplier's approval.",
                403,
            )

        state = self._state(licence, now)
        if licence["status"] == "revoked" or state == "revoked":
            raise LicenceFailure(
                E.LICENCE_REVOKED, "This licence has been revoked.", 403
            )
        if licence["status"] == "suspended" or state == "suspended":
            raise LicenceFailure(
                E.LICENCE_SUSPENDED, "This licence is suspended.", 403
            )
        if state == "expired":
            raise LicenceFailure(
                E.LICENCE_EXPIRED,
                "This licence has expired and its grace period has ended.",
                403,
            )

        self.store.revoke_session(conn, session["id"])
        refresh, new_digest = new_refresh_token()
        self.store.create_session(
            conn,
            session_id=new_id(),
            licence_id=licence["licence_id"],
            device_id=device["id"],
            digest=new_digest,
            expires_at=now + REFRESH_TTL,
        )
        self.store.touch_device(
            conn, device["id"], app_version=app_version, fingerprint=fingerprint
        )
        self.store.touch_code_for_device(conn, device["id"])
        seat_id = device["seat_id"] or ""
        token = self._token_for(
            conn, licence, device, seat_id, fingerprint, app_version
        )
        seats_used = self.store.count_active_devices(conn, licence["licence_id"])
        return self._session_json(licence, token, refresh, seats_used)

    def _persist_heartbeat_refusal(
        self, exc: LicenceFailure, ip: str
    ) -> None:
        """Persist side effects a rolled-back heartbeat transaction lost.

        A hardware change must leave the device pending so an operator can
        approve it; an expired or revoked session must stay revoked.
        """
        context = exc.context or {}
        if not context:
            return
        try:
            with db.transaction() as conn:
                session_id = context.get("session_id")
                if session_id:
                    self.store.revoke_session(conn, str(session_id))
                device_id = context.get("device_id")
                if device_id:
                    fingerprint = str(context.get("fingerprint") or "")
                    self.store.set_device_pending(conn, str(device_id), fingerprint)
                    self.store.add_event(
                        conn,
                        event="device_mismatch",
                        licence_id=context.get("licence_id"),
                        device_id=str(device_id),
                        actor="app",
                        ip=ip,
                        detail="hardware fingerprint changed; approval required",
                    )
        except Exception:  # pragma: no cover - never mask the refusal
            pass

    def _audit_refusal(self, event: str, code: str, ip: str) -> None:
        """Record a refusal after its transaction rolled back.

        The seat claim transaction must not leave a row behind, so the audit
        event is written separately. It never includes the code or token.
        """
        try:
            with db.transaction() as conn:
                self.store.add_event(
                    conn,
                    event=event,
                    actor="app",
                    ip=ip,
                    detail=code,
                )
        except Exception:  # pragma: no cover - audit must never mask the refusal
            pass

    # --------------------------------------------------------------- helpers
    def _require_licence(
        self, conn: Any, licence_id: str, *, for_update: bool = False
    ) -> dict[str, Any]:
        row = self.store.get_licence(conn, licence_id, for_update=for_update)
        if row is None:
            raise LicenceFailure(E.NOT_FOUND, "Licence not found.", 404)
        return row

    def _state(self, licence: dict[str, Any], now: datetime) -> str:
        if licence["status"] == "revoked":
            return "revoked"
        if licence["status"] == "suspended":
            return "suspended"
        expires = _aware(licence["expires_at"])
        assert expires is not None
        if now > expires + timedelta(days=DEFAULT_GRACE_DAYS):
            return "expired"
        if now > expires:
            return "in_grace"
        return "active"

    def _token_for(
        self,
        conn: Any,
        licence: dict[str, Any],
        device: dict[str, Any],
        seat_id: str,
        fingerprint: str,
        app_version: str,
    ) -> IssuedToken:
        now = self.now()
        ttl = max(300, int(settings.licence_token_ttl_seconds))
        expires = now + timedelta(seconds=ttl)
        jti = new_id()
        features = self._features(licence)
        payload = {
            "licence_id": licence["licence_id"],
            "school_id": licence["school_code"],
            "school_name": licence["school_name"],
            "plan": licence["plan"],
            "seats": int(licence["seats"]),
            "issued_at": iso(_aware(licence["issued_at"]) or now),
            "expires_at": iso(_aware(licence["expires_at"]) or now),
            "duration_label": self._duration_label(licence),
            "machine_id": fingerprint,
            "issued_to": licence.get("issued_to") or "",
            "notes": licence.get("notes") or "",
            "features": features,
            "device_fingerprint": fingerprint,
            "device_id": device["id"],
            "seat_id": seat_id,
            "app_version": app_version,
            "state": self._state(licence, now),
            "jti": jti,
            "iat": int(now.timestamp()),
            "nbf": int((now - timedelta(seconds=settings.licence_clock_skew_seconds)).timestamp()),
            "exp": int(expires.timestamp()),
            "server_time": iso(now),
        }
        token = self.signer.sign(payload)
        self.store.record_jti(
            conn,
            jti=jti,
            licence_id=licence["licence_id"],
            device_id=device["id"],
            issued_at=now,
            expires_at=expires,
        )
        return IssuedToken(token=token, jti=jti, issued_at=now, expires_at=expires)

    def _session_json(
        self,
        licence: dict[str, Any],
        token: IssuedToken,
        refresh: str,
        seats_used: int,
    ) -> dict[str, Any]:
        summary = self._licence_summary(licence)
        summary["seatsUsed"] = seats_used
        summary["seatsAvailable"] = max(0, int(licence["seats"]) - seats_used)
        return {
            "accepted": True,
            "message": "",
            "token": token.token,
            "refreshToken": refresh,
            "tokenExpiresAt": iso(token.expires_at),
            "serverTime": iso(token.issued_at),
            "heartbeatIntervalSeconds": int(settings.licence_heartbeat_interval_seconds),
            "heartbeatGraceSeconds": int(settings.licence_heartbeat_grace_seconds),
            "licence": summary,
        }

    def _features(self, licence: dict[str, Any]) -> list[str]:
        raw = licence.get("features")
        if not raw:
            return PLANS.get(licence["plan"], PLANS["standard"])
        try:
            import json

            value = json.loads(raw)
            if isinstance(value, list):
                return [str(item) for item in value]
        except (TypeError, ValueError):
            pass
        return PLANS.get(licence["plan"], PLANS["standard"])

    def _duration_label(self, licence: dict[str, Any]) -> str:
        issued = _aware(licence["issued_at"])
        expires = _aware(licence["expires_at"])
        if expires and expires.year >= 9000:
            return "lifetime"
        if issued and expires:
            seconds = max(0, int((expires - issued).total_seconds()))
            # Demo terms are issued in minutes/seconds, so whole days would
            # label a half-hour licence "0 days".
            if seconds < 60:
                return f"{seconds} second{'s' if seconds != 1 else ''}"
            if seconds < 3600:
                minutes = seconds // 60
                return f"{minutes} minute{'s' if minutes != 1 else ''}"
            if seconds < 86_400:
                hours = seconds // 3600
                return f"{hours} hour{'s' if hours != 1 else ''}"
            days = seconds // 86_400
            return f"{days} day{'s' if days != 1 else ''}"
        return ""

    def _licence_summary(self, row: dict[str, Any]) -> dict[str, Any]:
        return {
            "licenceId": row["licence_id"],
            "schoolCode": row["school_code"],
            "schoolName": row["school_name"],
            "plan": row["plan"],
            "planCode": row.get("plan_code") or None,
            "seats": int(row["seats"]),
            "issuedAt": iso(_aware(row["issued_at"]) or self.now()),
            "expiresAt": iso(_aware(row["expires_at"]) or self.now()),
            "status": row["status"],
            "durationLabel": self._duration_label(row),
            "features": self._features(row),
        }

    def _licence_json(self, conn: Any, row: dict[str, Any]) -> dict[str, Any]:
        codes = self.store.list_codes(conn, row["licence_id"])
        devices = self.store.list_devices(conn, row["licence_id"])
        names = {device["id"]: device["device_name"] or "" for device in devices}
        used = sum(
            1
            for device in devices
            if device["status"] == "active"
            and (device.get("kind") or "computer") != "phone"
        )
        phones = sum(
            1
            for device in devices
            if device["status"] == "active" and device.get("kind") == "phone"
        )
        return {
            **self._licence_summary(row),
            "seatsUsed": used,
            "seatsAvailable": max(0, int(row["seats"]) - used),
            "phonesUsed": phones,
            "phonesAllowed": self._phones_allowed(row),
            "issuedTo": row.get("issued_to") or "",
            "notes": row.get("notes") or "",
            "revokedAt": iso(_aware(row.get("revoked_at"))) if row.get("revoked_at") else None,
            "revokedReason": row.get("revoked_reason") or "",
            "suspendedAt": iso(_aware(row.get("suspended_at"))) if row.get("suspended_at") else None,
            "suspendedReason": row.get("suspended_reason") or "",
            "codes": [
                {
                    "codeId": code["id"],
                    "seatNo": int(code["seat_no"]),
                    "status": code["status"],
                    "deviceName": code["device_name"] or "",
                    "activatedAt": iso(_aware(code["activated_at"])) if code["activated_at"] else None,
                    "lastSeenAt": iso(_aware(code["last_seen_at"])) if code["last_seen_at"] else None,
                }
                for code in codes
            ],
            "devices": [
                {
                    "deviceId": device["id"],
                    "seatId": device["seat_id"],
                    "name": device["device_name"] or "",
                    "machineId": device["machine_id"],
                    "status": device["status"],
                    "appVersion": device["app_version"],
                    "activatedAt": iso(_aware(device["activated_at"])) if device["activated_at"] else None,
                    "lastSeenAt": iso(_aware(device["last_seen_at"])) if device["last_seen_at"] else None,
                    "revokedReason": device["revoked_reason"] or "",
                    "kind": device.get("kind") or "computer",
                    "pairedBy": names.get(device.get("paired_by") or "", "")
                    if device.get("paired_by")
                    else "",
                }
                for device in devices
            ],
        }
