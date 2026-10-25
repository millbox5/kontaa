"""Server-managed licensing.

Short single-use codes activate seats; the server signs a short-lived Ed25519
token that the app verifies offline. Heartbeats rotate that token and let the
server revoke a device or an entire licence.
"""

from app.licensing.errors import LicenceFailure
from app.licensing.service import LicenceService

__all__ = ["LicenceFailure", "LicenceService"]
