from __future__ import annotations

import pytest
from fastapi import HTTPException

from app.api import auth
from app.services import email_sender
from app.services.otp_store import OtpStore
from app.settings import settings


def test_verification_email_uses_the_brand_logo_and_code():
    subject, html, text = email_sender.render_code_email(
        purpose="verify_email",
        code="482913",
        minutes=5,
        recipient_name="Jane",
    )

    assert subject == "Verify your Kontaa email"
    assert "cid:kontaa-logo" in html
    assert "482913" in html
    assert "482913" in text
    assert "Jane" in html
    assert "KONTAA" in html


def test_recipient_name_is_escaped_in_the_html_body():
    _, html, text = email_sender.render_code_email(
        purpose="staff_invite",
        code="123456",
        minutes=5,
        recipient_name="<b>Jane</b>",
    )

    assert "<b>Jane</b>" not in html
    assert "&lt;b&gt;Jane&lt;/b&gt;" in html
    assert "<b>Jane</b>" in text


def test_staff_invite_tells_the_recipient_to_share_the_code():
    subject, html, _ = email_sender.render_code_email(
        purpose="staff_invite",
        code="111222",
        minutes=5,
    )

    assert "account code" in subject.lower()
    assert "share the code" in html.lower()


def test_unknown_purpose_falls_back_to_email_verification_copy():
    subject, _, _ = email_sender.render_code_email(
        purpose="something-else",
        code="123456",
        minutes=5,
    )

    assert subject == "Verify your Kontaa email"


def test_otp_store_honours_the_resend_cooldown():
    store = OtpStore()
    store.issue("teacher@example.com")

    assert store.retry_after("teacher@example.com") > 0

    store.verify("teacher@example.com", "wrong")
    store._challenges.pop("teacher@example.com")  # noqa: SLF001 - test reset
    assert store.retry_after("teacher@example.com") == 0


def test_resend_is_refused_until_the_cooldown_passes(monkeypatch):
    monkeypatch.setattr(
        email_sender,
        "send_otp_code",
        lambda **_kwargs: "email",
    )

    auth._issue_code(  # noqa: SLF001 - the endpoint delegates to this helper
        "new@example.com",
        purpose="verify_email",
        signing_in=False,
    )

    with pytest.raises(HTTPException) as caught:
        auth._issue_code(  # noqa: SLF001
            "new@example.com",
            purpose="verify_email",
            signing_in=False,
        )

    assert caught.value.status_code == 429


def test_production_never_returns_the_code_over_http(monkeypatch):
    monkeypatch.setattr(email_sender, "send_otp_code", lambda **_kwargs: "console")
    monkeypatch.setattr(settings, "environment", "production")

    response = auth._issue_code(  # noqa: SLF001
        "production-check@example.com",
        purpose="verify_email",
        signing_in=False,
    )

    assert response.delivery == "console"
    assert response.devCode is None


def test_development_returns_the_code_when_mail_is_unconfigured(monkeypatch):
    monkeypatch.setattr(email_sender, "send_otp_code", lambda **_kwargs: "console")
    monkeypatch.setattr(settings, "environment", "development")

    response = auth._issue_code(  # noqa: SLF001
        "development-check@example.com",
        purpose="verify_email",
        signing_in=False,
    )

    assert response.devCode is not None
    assert len(response.devCode) == 6


@pytest.mark.parametrize(
    ("purpose", "subject"),
    [
        ("password_setup", "Set up your Kontaa password"),
        ("password_reset", "Reset your Kontaa password"),
    ],
)
def test_password_codes_have_their_own_copy(purpose, subject):
    rendered_subject, html, text = email_sender.render_code_email(
        purpose=purpose,
        code="654321",
        minutes=5,
    )

    assert rendered_subject == subject
    assert "654321" in html
    assert "password" in text.lower()
