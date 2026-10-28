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


def test_licence_email_lists_every_code_and_the_school_details():
    subject, html, text = email_sender.render_licence_email(
        school_name="Kigali Primary <East>",
        codes=["123456", "654321"],
        plan="Standard",
        expires_on="1 November 2027",
        recipient_name="Bursar",
    )

    assert "activation codes" in subject.lower()
    assert "cid:kontaa-logo" in html
    assert "123456" in html and "654321" in html
    assert "Computer 1" in html and "Computer 2" in html
    assert "Standard" in html
    assert "1 November 2027" in text
    assert "Kigali Primary &lt;East&gt;" in html
    assert "Kigali Primary <East>" not in html


def test_an_admin_issued_licence_does_not_mention_a_payment():
    _, html, text = email_sender.render_licence_email(
        school_name="Kigali Primary",
        codes=["123456"],
        context="issued",
    )

    assert "has been issued" in text
    assert "payment" not in text.lower()
    assert "has been issued" in html


def test_a_single_licence_code_uses_the_large_code_block():
    subject, html, _ = email_sender.render_licence_email(
        school_name="Kigali Primary",
        codes=["123456"],
    )

    assert "activation code" in subject.lower()
    assert "123456" in html
    assert "Single-use activation code" in html


def test_a_licence_receipt_has_no_code_and_keeps_the_payment_details():
    subject, html, text = email_sender.render_licence_receipt(
        school_name="Kigali Primary <East>",
        plan="Standard",
        expires_on="1 November 2027",
        recipient_name="Bursar",
    )

    assert "active" in subject.lower()
    assert "activation code" not in text.lower()
    assert "123456" not in text and "123456" not in html
    assert "Standard" in html and "1 November 2027" in html
    assert "Kigali Primary &lt;East&gt;" in html
    assert "Kigali Primary <East>" not in html
    assert "never forward this code" not in html.lower()
