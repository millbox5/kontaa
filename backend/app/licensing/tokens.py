from __future__ import annotations

import base64
import hashlib
import json
import secrets
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from app.settings import settings

_BACKEND_ROOT = Path(__file__).resolve().parents[2]


def normalize_pem(value: str) -> str:
    """Accept a key pasted as one line with ``\\n`` escapes.

    Environment fields on managed hosts (and most `.env` parsers) keep the
    backslashes literal, so a PEM pasted there arrives on a single line.
    """
    text = value.strip()
    if "\\n" in text and "\n" not in text:
        text = text.replace("\\n", "\n")
    return text


def _load_private_key() -> Ed25519PrivateKey:
    if settings.licence_signing_key_pem.strip():
        key = serialization.load_pem_private_key(
            normalize_pem(settings.licence_signing_key_pem).encode("utf-8"),
            password=None,
        )
    else:
        path = Path(settings.licence_signing_key)
        if not path.is_absolute():
            path = _BACKEND_ROOT / path
        key = serialization.load_pem_private_key(path.read_bytes(), password=None)
    if not isinstance(key, Ed25519PrivateKey):
        raise RuntimeError("LICENCE_SIGNING_KEY is not an Ed25519 private key")
    return key


def check_signing_key() -> str:
    """Load the signing key now and return its public PEM.

    Signing happens lazily on the first activation or heartbeat, so a missing
    or malformed key would otherwise stay invisible until an app is refused
    with a generic ``server_error``. Called at start-up to surface that.
    """
    signer = TokenSigner()
    signer.sign({"probe": True})
    return signer.public_key_pem()


def canonical_bytes(payload: dict[str, Any]) -> bytes:
    """The exact bytes signed by the server and verified by the app.

    Sorted keys, compact separators, non-ASCII left raw. This matches
    ``OfflineLicenceCodec._canonicalBytes`` in the Flutter client.
    """
    unsigned = {k: v for k, v in payload.items() if k != "signature"}
    return json.dumps(
        unsigned, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def b64url_decode(value: str) -> bytes:
    padded = value + "=" * ((4 - len(value) % 4) % 4)
    return base64.urlsafe_b64decode(padded.encode("ascii"))


def iso(value: datetime) -> str:
    return value.astimezone(timezone.utc).replace(microsecond=0).isoformat().replace(
        "+00:00", "Z"
    )


@dataclass(slots=True)
class IssuedToken:
    token: str
    jti: str
    issued_at: datetime
    expires_at: datetime


class TokenSigner:
    def __init__(self, private_key: Ed25519PrivateKey | None = None) -> None:
        self._key = private_key or _load_private_key()

    @property
    def kid(self) -> str:
        return settings.licence_signing_kid

    def sign(self, payload: dict[str, Any]) -> str:
        body = dict(payload)
        body.setdefault("v", 1)
        body.setdefault("typ", "licence")
        body.setdefault("kid", self.kid)
        signature = self._key.sign(canonical_bytes(body))
        body["signature"] = b64url(signature)
        return b64url(
            json.dumps(
                body, sort_keys=True, separators=(",", ":"), ensure_ascii=False
            ).encode("utf-8")
        )

    def public_key_pem(self) -> str:
        return (
            self._key.public_key()
            .public_bytes(
                encoding=serialization.Encoding.PEM,
                format=serialization.PublicFormat.SubjectPublicKeyInfo,
            )
            .decode("ascii")
        )


def verify_token(token: str, public_key_pem: str | None = None) -> dict[str, Any]:
    """Verify a token. Used by tests and by the admin panel's diagnostic page."""
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

    payload = json.loads(b64url_decode(token))
    if not isinstance(payload, dict):
        raise ValueError("token payload is not an object")
    signature = b64url_decode(str(payload.get("signature") or ""))
    key: Ed25519PublicKey
    if public_key_pem:
        loaded = serialization.load_pem_public_key(public_key_pem.encode("utf-8"))
        if not isinstance(loaded, Ed25519PublicKey):
            raise ValueError("public key is not Ed25519")
        key = loaded
    else:
        path = Path(settings.licence_signing_key)
        if not path.is_absolute():
            path = _BACKEND_ROOT / path
        loaded = serialization.load_pem_private_key(path.read_bytes(), password=None)
        key = loaded.public_key()  # type: ignore[union-attr]
    key.verify(signature, canonical_bytes(payload))
    return payload


def new_refresh_token() -> tuple[str, str]:
    """Return ``(plaintext, sha256)`` for a rotating refresh token.

    Only the hash is stored. A database leak cannot be replayed as a session.
    """
    raw = secrets.token_urlsafe(48)
    return raw, hashlib.sha256(raw.encode("ascii")).hexdigest()


def refresh_hash(raw: str) -> str:
    return hashlib.sha256((raw or "").encode("ascii")).hexdigest()
