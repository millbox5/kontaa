"""Password hashing for cloud sign-in.

Stdlib only: PBKDF2-HMAC-SHA256 with a per-user random salt. No external
dependency, and the stored format carries its own iteration count so the cost
can be raised later without invalidating existing hashes.

A stored password is two columns on ``users``:
  * ``password_salt`` — the salt, hex-encoded.
  * ``password_hash`` — ``pbkdf2_sha256$<iterations>$<derived-key-hex>``.

PocketBase's bcrypt hashes cannot be imported, so migrated accounts start with
both columns NULL and ``must_change_password = 1``; they set a password through
the emailed-code reset flow before they can sign in.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets

_ALGORITHM = "pbkdf2_sha256"
_ITERATIONS = 210_000
_SALT_BYTES = 16


def hash_password(password: str) -> tuple[str, str]:
    """Return ``(password_hash, password_salt)`` for a new or changed password."""
    salt = secrets.token_hex(_SALT_BYTES)
    derived = _derive(password, salt, _ITERATIONS)
    return f"{_ALGORITHM}${_ITERATIONS}${derived}", salt


def verify_password(password: str, stored_hash: str | None, salt: str | None) -> bool:
    """Whether [password] matches a stored hash. False for an unset password."""
    if not stored_hash or not salt:
        return False
    try:
        algorithm, iterations_text, expected = stored_hash.split("$", 2)
    except ValueError:
        return False
    if algorithm != _ALGORITHM:
        return False
    try:
        iterations = int(iterations_text)
    except ValueError:
        return False
    candidate = _derive(password, salt, iterations)
    return hmac.compare_digest(candidate, expected)


def _derive(password: str, salt: str, iterations: int) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt.encode("utf-8"), iterations
    ).hex()
