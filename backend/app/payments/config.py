"""Works out how payments should run from what the deployment provides.

Kept forgiving on purpose: a deployment that has entered its InTouchPay
credentials clearly wants real payments, so it should not also have to know
about PAYMENTS_MODE and PUBLIC_BASE_URL before anything happens.
"""

from __future__ import annotations

from typing import Any

from app.settings import settings


def credentials_present() -> bool:
    return all(
        (value or "").strip()
        for value in (
            settings.intouch_username,
            settings.intouch_account_no,
            settings.intouch_partner_password,
        )
    )


def effective_mode() -> str:
    """`live` or `mock`.

    An explicit PAYMENTS_MODE wins. Left empty (or `auto`), payments are live
    as soon as the InTouchPay credentials are set, and mock until then.
    """
    explicit = (settings.payments_mode or "").strip().lower()
    if explicit in ("live", "mock"):
        return explicit
    return "live" if credentials_present() else "mock"


def request_base(request: Any) -> str | None:
    """The https address a request arrived on, as the outside world sees it.

    Behind a TLS-terminating proxy the app itself sees plain http, so the
    proxy's X-Forwarded-* headers are trusted for the scheme and host.
    """
    if request is None:
        return None
    headers = request.headers
    proto = (headers.get("x-forwarded-proto") or request.url.scheme or "").split(",")[0]
    host = (headers.get("x-forwarded-host") or headers.get("host") or "").split(",")[0]
    proto, host = proto.strip().lower(), host.strip()
    if proto != "https" or not host:
        return None
    return f"https://{host}"


def public_base(request: Any = None) -> str:
    """Where InTouchPay should post results: PUBLIC_BASE_URL, else the https
    address this request came in on, else empty."""
    configured = (settings.public_base_url or "").strip().rstrip("/")
    if configured:
        return configured
    return request_base(request) or ""


def missing(request: Any = None) -> list[str]:
    """Names (never values) of what real payments still need."""
    gaps: list[str] = []
    if (settings.payments_mode or "").strip().lower() == "mock":
        gaps.append("PAYMENTS_MODE is set to mock (remove it or set live)")
    for name, value in (
        ("INTOUCH_USERNAME", settings.intouch_username),
        ("INTOUCH_ACCOUNT_NO", settings.intouch_account_no),
        ("INTOUCH_PARTNER_PASSWORD", settings.intouch_partner_password),
    ):
        if not (value or "").strip():
            gaps.append(name)
    base = public_base(request)
    if not base:
        gaps.append("PUBLIC_BASE_URL (an https address InTouchPay can reach)")
    elif not base.startswith("https://"):
        gaps.append("PUBLIC_BASE_URL must start with https://")
    return gaps
