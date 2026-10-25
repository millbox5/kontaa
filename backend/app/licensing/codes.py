from __future__ import annotations

import hashlib
import hmac
import secrets
import threading
import time
from collections import deque

from app.licensing.errors import MALFORMED_CODE, LicenceFailure
from app.settings import settings

# Avoid 0/O and 1/I so a code can be read aloud without ambiguity. The client
# accepts only digits today, so these are still digits.
_CODE_DIGITS = "23456789"


def normalize_code(raw: str) -> str:
    """Strip spaces and dashes; keep digits only.

    The UI shows codes as ``123 456`` for readability. Accepting that spelling
    as well as the compact one costs nothing and prevents support calls.
    """
    cleaned = "".join(ch for ch in (raw or "") if ch.isdigit())
    if len(cleaned) != 6:
        raise LicenceFailure(MALFORMED_CODE, "Enter the six-digit activation code.")
    return cleaned


def generate_code() -> str:
    """A cryptographically random six-digit code.

    ``secrets`` is deliberate: codes are credentials, not lottery tickets.
    """
    return "".join(secrets.choice(_CODE_DIGITS) for _ in range(6))


def code_hash(code: str) -> str:
    """HMAC-SHA256 of a normalized code.

    The database stores only this value. A stolen database cannot be used to
    activate seats, and support can never read a school's unused code back.
    """
    normalized = normalize_code(code)
    return hmac.new(
        settings.licence_code_pepper.encode("utf-8"),
        normalized.encode("ascii"),
        hashlib.sha256,
    ).hexdigest()


def unique_codes(count: int, *, existing: set[str] | None = None) -> list[str]:
    """Generate ``count`` distinct codes, avoiding hashes already in use."""
    used = set(existing or ())
    out: list[str] = []
    while len(out) < count:
        candidate = generate_code()
        digest = code_hash(candidate)
        if digest in used:
            continue
        used.add(digest)
        out.append(candidate)
    return out


class AttemptLimiter:
    """Small in-process brute-force guard.

    A single API process is the deployment shape here; if licensing is ever
    scaled horizontally this should move to MySQL. It is intentionally not
    backed by a table so a failed attempt cannot become a write amplification
    vector.
    """

    def __init__(self, *, limit: int, window_seconds: int) -> None:
        self.limit = max(1, limit)
        self.window = max(1, window_seconds)
        self._hits: dict[str, deque[float]] = {}
        self._lock = threading.Lock()

    def _trim(self, key: str, now: float) -> deque[float]:
        hits = self._hits.setdefault(key, deque())
        cutoff = now - self.window
        while hits and hits[0] < cutoff:
            hits.popleft()
        return hits

    def check(self, *keys: str) -> None:
        now = time.monotonic()
        with self._lock:
            for key in keys:
                if len(self._trim(key, now)) >= self.limit:
                    raise LicenceFailure(
                        "rate_limited",
                        "Too many activation attempts. Wait a few minutes and try again.",
                        status_code=429,
                    )

    def fail(self, *keys: str) -> None:
        now = time.monotonic()
        with self._lock:
            for key in keys:
                self._trim(key, now).append(now)

    def reset(self, *keys: str) -> None:
        with self._lock:
            for key in keys:
                self._hits.pop(key, None)
