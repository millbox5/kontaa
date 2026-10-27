from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

# Stable machine-readable reasons. The app maps these to operator wording; do
# not rename them without a client release that understands the new spelling.
INVALID_CODE = "invalid_code"
MALFORMED_CODE = "malformed_code"
CODE_USED = "code_used"
CODE_REVOKED = "code_revoked"
SEAT_LIMIT_REACHED = "seat_limit_reached"
DEVICE_ALREADY_ACTIVATED = "device_already_activated"
LICENCE_EXPIRED = "licence_expired"
LICENCE_REVOKED = "licence_revoked"
LICENCE_SUSPENDED = "licence_suspended"
LICENCE_NOT_YET_VALID = "licence_not_yet_valid"
DEVICE_REVOKED = "device_revoked"
DEVICE_MISMATCH = "device_mismatch"
DEVICE_PENDING_APPROVAL = "device_pending_approval"
INVALID_REFRESH = "invalid_refresh"
RATE_LIMITED = "rate_limited"
NOT_FOUND = "not_found"
SERVER_ERROR = "server_error"
# Phone pairing by QR code.
PAIRING_INVALID = "pairing_invalid"
PAIRING_EXPIRED = "pairing_expired"
PHONE_LIMIT_REACHED = "phone_limit_reached"
NOT_A_COMPUTER = "not_a_computer"


@dataclass(slots=True)
class LicenceFailure(Exception):
    """A refusal that is safe to show to the app or the admin panel."""

    code: str
    message: str
    status_code: int = 400
    # Optional state the caller must persist after the transaction rolls back.
    # A refusal raised inside a transaction otherwise discards its own writes.
    context: dict[str, Any] = field(default_factory=dict)

    def __str__(self) -> str:  # pragma: no cover - trivial
        return self.message
