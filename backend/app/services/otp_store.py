"""One-time passcode challenges and the sessions they produce.

Kept in memory for now: an OTP lives for a few minutes and a restart simply
asks the user for a fresh code. Swap the two dicts for Redis/MySQL when the
school server runs more than one process — the interface is what matters.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets
import time
from dataclasses import dataclass, field

from ..settings import settings


def _dialect() -> str:
    """Human-readable name for a rollover cookbook, used in logs only."""
    return "pbkdf2-ish-in-memory"


@dataclass
class Challenge:
    """A pending code for one email address."""

    email: str
    code_hash: str
    expires_at: float
    attempts: int = 0
    created_at: float = field(default_factory=time.time)

    @property
    def expired(self) -> bool:
        return time.time() >= self.expires_at


@dataclass
class Session:
    """A signed-in cloud account, keyed by its bearer token."""

    token: str
    email: str
    display_name: str
    role: str
    install_id: str
    created_at: float
    expires_at: float


def _hash_code(email: str, code: str) -> str:
    """Codes are stored hashed so a log dump or heap dump cannot be replayed."""
    material = f"{settings.auth_secret}:{email.lower()}:{code}".encode()
    return hashlib.sha256(material).hexdigest()


class OtpStore:
    def __init__(self) -> None:
        self._challenges: dict[str, Challenge] = {}
        self._sessions: dict[str, Session] = {}

    # ------------------------------------------------------------------ codes

    def issue(self, email: str) -> str:
        """Creates a fresh code for [email] and returns it in clear text once."""
        address = email.strip().lower()
        code = f"{secrets.randbelow(1_000_000):06d}"
        self._challenges[address] = Challenge(
            email=address,
            code_hash=_hash_code(address, code),
            expires_at=time.time() + settings.otp_ttl_seconds,
        )
        return code

    def verify(self, email: str, code: str) -> tuple[bool, str]:
        """Checks a code, burning attempts so it cannot be brute-forced."""
        address = email.strip().lower()
        challenge = self._challenges.get(address)
        if challenge is None:
            return False, "Request a new code."
        if challenge.expired:
            self._challenges.pop(address, None)
            return False, "That code expired. Request a new one."

        challenge.attempts += 1
        if challenge.attempts > settings.otp_max_attempts:
            self._challenges.pop(address, None)
            return False, "Too many attempts. Request a new code."

        if not hmac.compare_digest(challenge.code_hash, _hash_code(address, code)):
            return False, "That code is not correct."

        self._challenges.pop(address, None)
        return True, ""

    def seconds_remaining(self, email: str) -> int:
        challenge = self._challenges.get(email.strip().lower())
        if challenge is None:
            return 0
        return max(0, int(challenge.expires_at - time.time()))

    def retry_after(self, email: str) -> int:
        """Seconds until another code may be sent to [email].

        A pending challenge that has already expired does not block a resend:
        the caller is meant to issue a fresh one in that case.
        """
        challenge = self._challenges.get(email.strip().lower())
        if challenge is None or challenge.expired:
            return 0
        return max(
            0,
            int(challenge.created_at + settings.otp_resend_seconds - time.time()),
        )

    # --------------------------------------------------------------- sessions

    def start_session(
        self,
        *,
        email: str,
        display_name: str,
        role: str,
        install_id: str,
    ) -> Session:
        address = email.strip().lower()
        token = secrets.token_urlsafe(32)
        now = time.time()
        session = Session(
            token=token,
            email=address,
            display_name=display_name,
            role=role,
            install_id=install_id,
            created_at=now,
            expires_at=now + settings.session_ttl_seconds,
        )
        self._sessions[token] = session
        return session

    def session_for(self, token: str) -> Session | None:
        session = self._sessions.get(token)
        if session is None:
            return None
        if time.time() >= session.expires_at:
            self._sessions.pop(token, None)
            return None
        return session

    def end_session(self, token: str) -> None:
        self._sessions.pop(token, None)

    # ------------------------------------------------------------------ roles

    def role_for_new_account(self, install_id: str) -> str:
        """The first account on an installation administers it."""
        for session in self._sessions.values():
            if session.install_id == install_id:
                return "viewer"
        return "school_admin"


store = OtpStore()
