#!/usr/bin/env python3
"""rssms-license — issue and check offline licence keys for RSSMS.

A licence key is a single pasteable line: base64 of a signed JSON payload.
Verification is Ed25519 against the public key bundled with the app, so it
works with no server, no network and no clock beyond the machine's own.

    rssms-license generate --school-id GH-9558 --school-name "Green Hills" \
        --plan standard --duration 1y --out green-hills.key
    rssms-license verify   --key "$(cat green-hills.key)"
    rssms-license inspect  --key "$(cat green-hills.key)"

Durations: 90s, 5m, 1h, 12h, 30d, 2w, 1y, or `lifetime`. `--expires
YYYY-MM-DD` sets an exact end date instead.
"""
from __future__ import annotations

import argparse
import base64
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

try:
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import (
        Ed25519PrivateKey,
        Ed25519PublicKey,
    )
except ImportError:  # pragma: no cover - operator environment
    sys.exit(
        "rssms-license needs the 'cryptography' package.\n"
        "  pip install cryptography"
    )

HERE = Path(__file__).resolve().parent
DEFAULT_PRIVATE = HERE / "keys" / "private.pem"
# The app bundles this one; it can only verify, never issue.
DEFAULT_PUBLIC = HERE.parent.parent / "assets" / "keys" / "public.pem"

VERSION = 1
SUPPORTED_PLANS = ("basic", "standard", "premium")

# Longest unit first, so `1y` is never read as `1` + `y`-something else.
_UNIT_SECONDS = {
    "s": 1,
    "m": 60,
    "h": 3600,
    "d": 86400,
    "w": 604800,
    "y": 31536000,  # 365 days, as the app expects
}


class LicenseError(Exception):
    """Anything the operator can fix by reading the message."""


# --------------------------------------------------------------------------- #
# Durations
# --------------------------------------------------------------------------- #

_UNIT_NOUN = {
    "s": "second",
    "m": "minute",
    "h": "hour",
    "d": "day",
    "w": "week",
    "y": "year",
}


def _plural(word: str, amount: float) -> str:
    return f"{amount:g} {word}{'s' if amount != 1 else ''}"


def label_for(seconds: int | None, unit: str = "", amount: float = 0.0) -> str:
    """A label a person recognises, used in the app's banner.

    When the operator asked for a specific unit (`30d`) the label keeps that
    unit rather than being recomputed into something else (`4 weeks`), so the
    key says what they typed.
    """
    if seconds is None:
        return "lifetime"
    if unit and unit in _UNIT_NOUN and amount > 0:
        return _plural(_UNIT_NOUN[unit], amount)
    if seconds < 60:
        return _plural("second", seconds)
    if seconds < 3600:
        return _plural("minute", seconds // 60)
    if seconds < 86400:
        return _plural("hour", seconds // 3600)
    if seconds < 604800:
        return _plural("day", seconds // 86400)
    if seconds < 31536000:
        return _plural("week", seconds // 604800)
    return _plural("year", seconds // 31536000)


def human_duration(seconds: int) -> str:
    """A label derived purely from a length of time."""
    return label_for(seconds)


def parse_duration(text: str) -> tuple[int | None, str]:
    """Turn `1m`, `30d`, `lifetime` into ``(seconds, label)``.

    ``seconds`` is None for a lifetime key, which is what makes it never
    expire rather than expire at some far-off date.
    """
    raw = (text or "").strip().lower()
    if raw in ("lifetime", "forever", "never"):
        return None, "lifetime"
    if not raw:
        raise LicenseError("Give a duration, for example 1m, 1h, 30d, 1y, or lifetime.")

    suffix = raw[-1]
    if suffix not in _UNIT_SECONDS:
        raise LicenseError(
            f"Unknown duration '{text}'. Use a number with s, m, h, d, w or y "
            "(for example 5m, 1h, 30d, 1y), or the word lifetime."
        )
    try:
        amount = float(raw[:-1])
    except ValueError as exc:
        raise LicenseError(f"Unknown duration '{text}'. Try 1h, 30d, 1y or lifetime.") from exc
    if amount <= 0:
        raise LicenseError("A licence has to last longer than zero.")

    seconds = int(amount * _UNIT_SECONDS[suffix])
    if seconds < 60:
        raise LicenseError(
            "The shortest licence is 1 minute (1m). Use 1m for a demo key."
        )
    return seconds, label_for(seconds, suffix, amount)


def parse_expiry(text: str) -> tuple[datetime, str]:
    """`--expires 2027-01-01` -> an instant at the end of that UTC day."""
    raw = (text or "").strip()
    try:
        day = datetime.strptime(raw, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    except ValueError as exc:
        raise LicenseError("Use an exact date like --expires 2027-01-01.") from exc
    end = day + timedelta(days=1) - timedelta(seconds=1)
    seconds = int((end - datetime.now(timezone.utc)).total_seconds())
    if seconds <= 0:
        raise LicenseError(f"{raw} is in the past; that key would be born expired.")
    return end, human_duration(seconds)


# --------------------------------------------------------------------------- #
# Signing
# --------------------------------------------------------------------------- #


def _compact(payload: dict) -> bytes:
    """Canonical JSON bytes: sorted keys, no whitespace, raw UTF-8.

    The Flutter app rebuilds this exact string with jsonEncode, which does not
    escape non-ASCII either. Both sides must agree byte for byte, so this uses
    ensure_ascii=False rather than Python's escaping default.
    """
    return json.dumps(
        payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def canonical(payload: dict) -> bytes:
    """The exact bytes the signature covers.

    Everything except the signature itself, so a key cannot sign its own
    signature field. Sorted keys and no stray whitespace: the signer and the
    verifier must agree byte for byte, and hand-edited JSON must not be able
    to shift them.
    """
    return _compact({k: v for k, v in payload.items() if k != "signature"})


def load_private(path: Path) -> Ed25519PrivateKey:
    if not path.is_file():
        raise LicenseError(
            f"No signing key at {path}.\n"
            "Generate one with:\n"
            "  ssh-keygen -t ed25519 -f keys/private.pem -N '' -m PKCS8"
        )
    key = serialization.load_pem_private_key(path.read_bytes(), password=None)
    if not isinstance(key, Ed25519PrivateKey):
        raise LicenseError(f"{path} is not an Ed25519 private key.")
    return key


def load_public(path: Path) -> Ed25519PublicKey:
    if not path.is_file():
        raise LicenseError(
            f"No public key at {path}. The app bundles it as assets/keys/public.pem."
        )
    key = serialization.load_pem_public_key(path.read_bytes())
    if not isinstance(key, Ed25519PublicKey):
        raise LicenseError(f"{path} is not an Ed25519 public key.")
    return key


def sign(payload: dict, private_key: Ed25519PrivateKey) -> str:
    signature = private_key.sign(canonical(payload))
    return base64.urlsafe_b64encode(signature).decode("ascii").rstrip("=")


def encode_key(payload: dict) -> str:
    return base64.urlsafe_b64encode(_compact(payload)).decode("ascii").rstrip("=")


def decode_key(key: str) -> dict:
    """Split a pasteable key back into its payload. Does not verify."""
    text = (key or "").strip().strip('"').strip("'")
    if not text:
        raise LicenseError("Paste a licence key first.")
    padding = "=" * (-len(text) % 4)
    try:
        raw = base64.urlsafe_b64decode(text + padding)
        payload = json.loads(raw)
    except Exception as exc:
        raise LicenseError(
            "That does not look like a licence key. Keys are one long line "
            "starting with 'eyJ' — check nothing was cut off when copying."
        ) from exc
    if not isinstance(payload, dict):
        raise LicenseError("That key does not contain a licence.")
    return payload


def verify_key(key: str, public_key: Ed25519PublicKey) -> dict:
    """Check the signature and return the payload. Raises LicenseError."""
    payload = decode_key(key)
    signature_b64 = payload.get("signature")
    if not signature_b64:
        raise LicenseError("This key is not signed.")
    padding = "=" * (-len(str(signature_b64)) % 4)
    try:
        signature = base64.urlsafe_b64decode(str(signature_b64) + padding)
        public_key.verify(signature, canonical(payload))
    except InvalidSignature as exc:
        raise LicenseError(
            "This key's signature does not check out. It was not issued with "
            "this system's signing key — or it has been altered."
        ) from exc
    except Exception as exc:
        raise LicenseError(f"This key could not be read: {exc}") from exc
    return payload


# --------------------------------------------------------------------------- #
# Commands
# --------------------------------------------------------------------------- #


def cmd_generate(args: argparse.Namespace) -> int:
    now = datetime.now(timezone.utc)

    if args.expires:
        expires_at, label = parse_expiry(args.expires)
    else:
        seconds, label = parse_duration(args.duration)
        expires_at = None if seconds is None else now + timedelta(seconds=seconds)

    plan = (args.plan or "standard").strip().lower()
    if plan not in SUPPORTED_PLANS:
        raise LicenseError(
            f"Plan must be one of {', '.join(SUPPORTED_PLANS)}."
        )

    school_id = (args.school_id or "").strip()
    if not school_id:
        raise LicenseError("Give the school's code, for example --school-id GH-9558.")
    school_name = (args.school_name or "").strip() or school_id

    try:
        seats = int(args.seats)
    except (TypeError, ValueError) as exc:
        raise LicenseError("--seats must be a whole number, for example --seats 10.") from exc
    if seats <= 0:
        raise LicenseError("A licence has to allow at least one seat.")

    try:
        import uuid as _uuid
    except ImportError:  # pragma: no cover
        _uuid = None

    licence_id = (args.licence_id or "").strip() or (
        str(_uuid.uuid4()) if _uuid else f"{school_id}-{int(now.timestamp())}"
    )

    payload: dict = {
        "v": VERSION,
        "licence_id": licence_id,
        "school_id": school_id,
        "school_name": school_name,
        "plan": plan,
        "seats": seats,
        "issued_at": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "expires_at": (
            None if expires_at is None else expires_at.strftime("%Y-%m-%dT%H:%M:%SZ")
        ),
        "duration_label": label,
        # No machine binding today: one key activates every device the school
        # is allowed to run, which is what seats are for.
        "machine_id": args.machine_id or None,
        "issued_to": (args.issued_to or "").strip(),
        "notes": (args.notes or "").strip(),
    }
    payload["signature"] = sign(payload, load_private(args.keyfile))

    key = encode_key(payload)

    if args.out:
        out = Path(args.out).expanduser()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(key + "\n", encoding="utf-8")
        print(f"Key written to {out}")

    if args.json:
        print(json.dumps(payload, indent=2, sort_keys=True))
    else:
        print()
        print(key)
        print()
        print(f"  school   {school_name} ({school_id})")
        print(f"  plan     {plan}")
        print(f"  valid    {label}")
        print(f"  expires  {payload['expires_at'] or 'never (lifetime)'}")
        print()
        print("Paste the key line above into the app under Settings → Licence.")
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    payload = verify_key(args.key, load_public(args.pubfile))
    expires = payload.get("expires_at")
    if expires:
        end = datetime.strptime(expires, "%Y-%m-%dT%H:%M:%SZ").replace(
            tzinfo=timezone.utc
        )
        left = int((end - datetime.now(timezone.utc)).total_seconds())
        state = "EXPIRED" if left <= 0 else f"valid, {human_duration(left)} left"
    else:
        state = "ACTIVE (lifetime)"

    print("✓ Signature is valid.")
    print(f"  school   {payload.get('school_name')} ({payload.get('school_id')})")
    print(f"  plan     {payload.get('plan')}")
    print(f"  issued   {payload.get('issued_at')}")
    print(f"  expires  {expires or 'never (lifetime)'}")
    print(f"  state    {state}")
    return 0


def cmd_inspect(args: argparse.Namespace) -> int:
    """Dump the payload with no signature check — for debugging a key."""
    payload = decode_key(args.key)
    print(json.dumps(payload, indent=2, sort_keys=True))
    print("\n(no signature check performed — use 'verify' for that)")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="rssms-license",
        description="Issue and check offline RSSMS licence keys.",
    )
    parser.add_argument(
        "--keyfile",
        type=Path,
        default=DEFAULT_PRIVATE,
        help="Ed25519 private key used to sign (default: keys/private.pem)",
    )
    parser.add_argument(
        "--pubfile",
        type=Path,
        default=DEFAULT_PUBLIC,
        help="Ed25519 public key used to verify (default: assets/keys/public.pem)",
    )

    sub = parser.add_subparsers(dest="command", required=True)

    gen = sub.add_parser("generate", help="Issue a new licence key.")
    gen.add_argument("--school-id", required=True)
    gen.add_argument("--school-name", default="")
    gen.add_argument("--plan", default="standard", choices=SUPPORTED_PLANS)
    gen.add_argument(
        "--duration",
        default="1y",
        help="1m, 1h, 12h, 30d, 2w, 1y, or lifetime (default: 1y)",
    )
    gen.add_argument("--expires", default="", help="Exact end date, e.g. 2027-01-01")
    gen.add_argument("--seats", default="10", help="User accounts allowed (default: 10)")
    gen.add_argument("--licence-id", default="", help="Override the generated licence id.")
    gen.add_argument("--issued-to", default="", help="Who the key was given to.")
    gen.add_argument("--notes", default="", help="Free-text note stored in the key.")
    gen.add_argument("--machine-id", default="")
    gen.add_argument("--out", default="", help="Also write the key to this file.")
    gen.add_argument("--json", action="store_true", help="Print the signed payload.")
    gen.set_defaults(func=cmd_generate)

    ver = sub.add_parser("verify", help="Check a key's signature and state.")
    ver.add_argument("--key", required=True)
    ver.set_defaults(func=cmd_verify)

    ins = sub.add_parser("inspect", help="Show a key's payload without verifying.")
    ins.add_argument("--key", required=True)
    ins.set_defaults(func=cmd_inspect)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except LicenseError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
