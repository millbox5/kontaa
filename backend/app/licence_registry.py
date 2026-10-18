"""Licence minting, storage and verification for the kontaa platform.

This module is deliberately dependency-free (standard library only) so the
admin CLI can import it without pulling in FastAPI or pydantic.

The key format mirrors the Flutter client's ``LicenceCodec`` exactly:

    <base64url(payload JSON)>.<base64url(HMAC-SHA256)>

The payload is a compact JSON object whose fields are read by
``LicencePayload.fromJson`` on the client. The signature is an HMAC-SHA256 over
the *encoded payload string*, keyed by the shared ``LICENCE_SECRET``. Whoever
holds the secret can mint keys; that is the intended trust model for now.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterable

# --------------------------------------------------------------------------- #
# Constants
# --------------------------------------------------------------------------- #

BACKEND_ROOT = Path(__file__).resolve().parent.parent

#: Shared development secret. Production deployments must override it through
#: the ``LICENCE_SECRET`` environment variable.
DEFAULT_SECRET = "kontaa-dev-licence-secret-change-me"

#: Feature bundles per plan, matching ``LicencePlan`` on the client.
PLANS: dict[str, list[str]] = {
    "basic": ["core"],
    "standard": ["core", "reports", "sync"],
    "premium": ["core", "reports", "sync", "multi_store", "audit"],
}

PLAN_LABELS: dict[str, str] = {
    "basic": "Basic",
    "standard": "Standard",
    "premium": "Premium",
}

#: Days of grace after expiry before writes stop, matching the client.
DEFAULT_GRACE_DAYS = 14

#: Registry record states.
STATUS_ACTIVE = "active"
STATUS_REVOKED = "revoked"


class LicenceError(Exception):
    """A licence key could not be read or was refused."""


# --------------------------------------------------------------------------- #
# Key codec
# --------------------------------------------------------------------------- #


def _b64e(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _b64d(text: str) -> bytes:
    padded = text + "=" * (-len(text) % 4)
    return base64.urlsafe_b64decode(padded.encode("ascii"))


def canonical_payload(payload: dict[str, Any]) -> str:
    """Compact JSON with a fixed key order.

    The order matters only for reproducibility of keys minted from the same
    payload; verification signs the encoded string, so any valid JSON decodes
    back on the client.
    """
    ordered = {
        "licenceId": payload["licenceId"],
        "schoolCode": payload["schoolCode"],
        "schoolName": payload["schoolName"],
        "plan": payload["plan"],
        "seats": int(payload["seats"]),
        "issuedAt": payload["issuedAt"],
        "expiresAt": payload["expiresAt"],
        "machineId": payload.get("machineId"),
        "issuedTo": payload.get("issuedTo", ""),
        "notes": payload.get("notes", ""),
    }
    return json.dumps(ordered, separators=(",", ":"), ensure_ascii=False)


def sign_key(payload: dict[str, Any], secret: str) -> str:
    """Return the signed, copy-pasteable licence key for ``payload``."""
    encoded = _b64e(canonical_payload(payload).encode("utf-8"))
    mac = hmac.new(
        secret.encode("utf-8"), encoded.encode("utf-8"), hashlib.sha256
    ).digest()
    return f"{encoded}.{_b64e(mac)}"


def read_key(key: str, secret: str) -> dict[str, Any]:
    """Verify a key's signature and return its payload.

    Raises [LicenceError] with a message safe to show to an operator.
    """
    trimmed = "".join(key.split())
    if not trimmed:
        raise LicenceError("No licence key was entered.")

    parts = trimmed.split(".")
    if len(parts) != 2 or not parts[0] or not parts[1]:
        raise LicenceError("This does not look like a licence key.")

    encoded, signature = parts
    expected = _b64e(
        hmac.new(
            secret.encode("utf-8"), encoded.encode("utf-8"), hashlib.sha256
        ).digest()
    )
    if not hmac.compare_digest(expected, signature):
        raise LicenceError("This licence key is not valid for this product.")

    try:
        payload = json.loads(_b64d(encoded).decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as exc:
        raise LicenceError("The licence key is damaged.") from exc

    if not isinstance(payload, dict):
        raise LicenceError("The licence key is damaged.")

    issued = parse_iso(payload.get("issuedAt"))
    expires = parse_iso(payload.get("expiresAt"))
    if (
        not payload.get("licenceId")
        or not payload.get("schoolCode")
        or issued is None
        or expires is None
        or not expires > issued
    ):
        raise LicenceError("The licence dates are impossible. Ask for a new one.")

    return payload


def machine_id_of(key: str) -> str | None:
    """The machine binding inside a key without needing the secret."""
    try:
        encoded = "".join(key.split()).split(".")[0]
        payload = json.loads(_b64d(encoded).decode("utf-8"))
        if isinstance(payload, dict):
            return payload.get("machineId")
    except (ValueError, UnicodeDecodeError, IndexError):
        return None
    return None


# --------------------------------------------------------------------------- #
# Date helpers
# --------------------------------------------------------------------------- #


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def iso(value: datetime) -> str:
    """ISO-8601 with millisecond precision in UTC, e.g. ``2026-01-01T00:00:00.000Z``."""
    value = value.astimezone(timezone.utc)
    return value.strftime("%Y-%m-%dT%H:%M:%S.") + f"{value.microsecond // 1000:03d}Z"


def parse_iso(value: str | None) -> datetime | None:
    if not value:
        return None
    text = value.strip().replace("Z", "+00:00")
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def add_months(value: datetime, months: int) -> datetime:
    """Add calendar months, clamping the day to the target month's length."""
    month_index = value.month - 1 + months
    year = value.year + month_index // 12
    month = month_index % 12 + 1
    day = min(value.day, _days_in_month(year, month))
    return value.replace(year=year, month=month, day=day)


def _days_in_month(year: int, month: int) -> int:
    if month == 12:
        nxt = datetime(year + 1, 1, 1, tzinfo=timezone.utc)
    else:
        nxt = datetime(year, month + 1, 1, tzinfo=timezone.utc)
    return (nxt - timedelta(days=1)).day


def expiry_from_now(
    *,
    days: int | None = None,
    months: int | None = None,
    years: int | None = None,
    on_date: datetime | None = None,
    now: datetime | None = None,
) -> datetime:
    """Resolve an expiry instant from a duration or an explicit date.

    Durations land at the end of the resulting day so the whole day stays
    licensed, matching the client evaluator which includes the expiry day.
    """
    base = now or utc_now()
    if on_date is not None:
        end = on_date.astimezone(timezone.utc)
    else:
        end = base
        if days:
            end = end + timedelta(days=days)
        if months:
            end = add_months(end, months)
        if years:
            end = add_months(end, years * 12)
    return end.replace(hour=23, minute=59, second=59, microsecond=0)


# --------------------------------------------------------------------------- #
# Registry
# --------------------------------------------------------------------------- #


@dataclass
class LicenceRecord:
    """One licence the admin has issued, plus its current state."""

    licenceId: str
    schoolCode: str
    schoolName: str
    plan: str
    seats: int
    issuedAt: str
    expiresAt: str
    machineId: str | None
    issuedTo: str
    notes: str
    key: str
    status: str = STATUS_ACTIVE
    createdAt: str = ""
    revokedAt: str | None = None
    revokedReason: str = ""
    boundInstallId: str | None = None
    boundMachineId: str | None = None

    @property
    def expires_at(self) -> datetime | None:
        return parse_iso(self.expiresAt)

    def days_remaining(self, now: datetime | None = None) -> int:
        expiry = self.expires_at
        if expiry is None:
            return 0
        today = (now or utc_now()).astimezone(timezone.utc)
        return (expiry.date() - today.date()).days

    def state(self, now: datetime | None = None) -> str:
        if self.status == STATUS_REVOKED:
            return "revoked"
        expiry = self.expires_at
        if expiry is None:
            return "invalid"
        now = now or utc_now()
        if now <= expiry:
            return "active"
        if now <= expiry + timedelta(days=DEFAULT_GRACE_DAYS):
            return "grace"
        return "expired"

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "LicenceRecord":
        known = {f for f in cls.__dataclass_fields__}
        return cls(**{k: v for k, v in data.items() if k in known})


def resolve_path(configured: str | Path | None) -> Path:
    """Resolve a configured registry path against the backend directory."""
    if not configured:
        return BACKEND_ROOT / "data" / "licences.json"
    path = Path(configured)
    return path if path.is_absolute() else BACKEND_ROOT / path


def registry_path() -> Path:
    """Absolute path of the JSON registry, honouring ``LICENCE_REGISTRY``."""
    configured = os.environ.get("LICENCE_REGISTRY") or os.environ.get(
        "KONTAA_LICENCE_REGISTRY"
    )
    return resolve_path(configured)


def secret_from_env() -> str:
    return os.environ.get("LICENCE_SECRET", DEFAULT_SECRET)


class LicenceRegistry:
    """A small JSON-backed store of issued licences."""

    def __init__(self, path: Path | None = None):
        self.path = path or registry_path()
        self._records: list[LicenceRecord] = []
        self.load()

    # ----------------------------------------------------------- persistence

    def load(self) -> None:
        self._records = []
        if not self.path.is_file():
            return
        try:
            raw = json.loads(self.path.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            return
        items: Iterable[Any]
        if isinstance(raw, dict):
            items = raw.get("licences", [])
        elif isinstance(raw, list):
            items = raw
        else:
            items = []
        for item in items:
            if isinstance(item, dict):
                try:
                    self._records.append(LicenceRecord.from_dict(item))
                except TypeError:
                    continue

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "version": 1,
            "updatedAt": iso(utc_now()),
            "licences": [r.to_dict() for r in self._records],
        }
        tmp = self.path.with_suffix(self.path.suffix + ".tmp")
        tmp.write_text(
            json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        tmp.replace(self.path)

    # -------------------------------------------------------------- queries

    def all(self) -> list[LicenceRecord]:
        return list(self._records)

    def find(self, licence_id: str) -> LicenceRecord | None:
        for record in self._records:
            if record.licenceId == licence_id:
                return record
        return None

    def by_school(self, school_code: str) -> list[LicenceRecord]:
        wanted = school_code.strip().lower()
        return [
            r for r in self._records if r.schoolCode.strip().lower() == wanted
        ]

    def summary(self, now: datetime | None = None) -> dict[str, int]:
        counts = {
            "total": len(self._records),
            "active": 0,
            "grace": 0,
            "expired": 0,
            "revoked": 0,
        }
        for record in self._records:
            counts[record.state(now)] = counts.get(record.state(now), 0) + 1
        return counts

    # -------------------------------------------------------------- changes

    def add(self, record: LicenceRecord) -> LicenceRecord:
        self._records = [
            r for r in self._records if r.licenceId != record.licenceId
        ]
        self._records.append(record)
        self.save()
        return record

    def revoke(self, licence_id: str, reason: str = "") -> LicenceRecord | None:
        record = self.find(licence_id)
        if record is None:
            return None
        record.status = STATUS_REVOKED
        record.revokedAt = iso(utc_now())
        record.revokedReason = reason
        self.save()
        return record

    def bind(
        self, licence_id: str, install_id: str, machine_id: str
    ) -> LicenceRecord | None:
        record = self.find(licence_id)
        if record is None or record.boundInstallId:
            return record
        record.boundInstallId = install_id
        record.boundMachineId = machine_id
        self.save()
        return record


# --------------------------------------------------------------------------- #
# Convenience operations
# --------------------------------------------------------------------------- #


def build_payload(
    *,
    school_code: str,
    school_name: str,
    plan: str = "standard",
    seats: int = 25,
    expires_at: datetime,
    issued_at: datetime | None = None,
    machine_id: str | None = None,
    issued_to: str = "",
    notes: str = "",
    licence_id: str | None = None,
) -> dict[str, Any]:
    if plan not in PLANS:
        plan = "standard"
    issued_at = issued_at or utc_now()
    if not expires_at > issued_at:
        raise LicenceError("The expiry date must be after today.")
    return {
        "licenceId": licence_id or f"KON-{uuid.uuid4().hex[:10].upper()}",
        "schoolCode": school_code.strip(),
        "schoolName": school_name.strip(),
        "plan": plan,
        "seats": int(seats),
        "issuedAt": iso(issued_at),
        "expiresAt": iso(expires_at),
        "machineId": (machine_id or "").strip() or None,
        "issuedTo": issued_to.strip() or school_name.strip(),
        "notes": notes.strip(),
    }


def issue(
    registry: LicenceRegistry,
    *,
    secret: str,
    school_code: str,
    school_name: str,
    plan: str = "standard",
    seats: int = 25,
    expires_at: datetime,
    issued_at: datetime | None = None,
    machine_id: str | None = None,
    issued_to: str = "",
    notes: str = "",
) -> LicenceRecord:
    """Mint a new licence, sign it, record it and return the stored record."""
    payload = build_payload(
        school_code=school_code,
        school_name=school_name,
        plan=plan,
        seats=seats,
        expires_at=expires_at,
        issued_at=issued_at,
        machine_id=machine_id,
        issued_to=issued_to,
        notes=notes,
    )
    key = sign_key(payload, secret)
    record = LicenceRecord(
        licenceId=payload["licenceId"],
        schoolCode=payload["schoolCode"],
        schoolName=payload["schoolName"],
        plan=payload["plan"],
        seats=payload["seats"],
        issuedAt=payload["issuedAt"],
        expiresAt=payload["expiresAt"],
        machineId=payload["machineId"],
        issuedTo=payload["issuedTo"],
        notes=payload["notes"],
        key=key,
        status=STATUS_ACTIVE,
        createdAt=iso(utc_now()),
    )
    registry.add(record)
    return record


def renew(
    registry: LicenceRegistry,
    *,
    secret: str,
    licence_id: str,
    expires_at: datetime,
    seats: int | None = None,
    plan: str | None = None,
    notes: str | None = None,
) -> LicenceRecord:
    """Re-issue an existing licence with a fresh expiry (and optional changes)."""
    record = registry.find(licence_id)
    if record is None:
        raise LicenceError(f"No licence with id {licence_id}.")

    payload = build_payload(
        school_code=record.schoolCode,
        school_name=record.schoolName,
        plan=plan or record.plan,
        seats=seats or record.seats,
        expires_at=expires_at,
        issued_at=utc_now(),
        machine_id=record.machineId,
        issued_to=record.issuedTo,
        notes=record.notes if notes is None else notes,
        licence_id=record.licenceId,
    )
    record.key = sign_key(payload, secret)
    record.plan = payload["plan"]
    record.seats = payload["seats"]
    record.issuedAt = payload["issuedAt"]
    record.expiresAt = payload["expiresAt"]
    record.notes = payload["notes"]
    record.status = STATUS_ACTIVE
    record.revokedAt = None
    record.revokedReason = ""
    registry.add(record)
    return record


def default_registry() -> LicenceRegistry:
    """A registry freshly loaded from disk, so CLI edits are seen live."""
    return LicenceRegistry()
