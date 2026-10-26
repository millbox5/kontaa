"""Delivery of one-time passcodes.

Email goes out over SMTP when the server is configured for it (any provider:
Gmail, Zoho, Postmark's SMTP, a school's own mail server). When SMTP is not
configured — a laptop, a demo, a school with no mail relay yet — the code is
written to the server log instead so the flow stays usable, and the HTTP
response tells the client which of the two happened.
"""

from __future__ import annotations

import logging
import smtplib
from email.mime.image import MIMEImage
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from html import escape as html_escape
from pathlib import Path

from ..settings import settings

logger = logging.getLogger(__name__)

LOGO_PATH = Path(__file__).resolve().parent.parent / "assets" / "kontaa-logo.png"
LOGO_CID = "kontaa-logo"

# The reasons Kontaa sends a code. The copy differs because a sign-in code
# is typed by its owner, while a staff invite code is read out to the
# administrator who is creating the account.
_PURPOSES: dict[str, dict[str, str]] = {
    "sign_in": {
        "subject": "Your Kontaa sign-in code",
        "heading": "Welcome back",
        "intro": (
            "Use the code below to finish signing in to Kontaa. "
            "It can only be used once."
        ),
        "footer_note": "If you did not try to sign in, you can ignore this email.",
    },
    "verify_email": {
        "subject": "Verify your Kontaa email",
        "heading": "Verify your email",
        "intro": (
            "Use the code below to confirm this email address for your "
            "Kontaa account. It can only be used once."
        ),
        "footer_note": "If you did not ask for this code, you can ignore this email.",
    },
    "staff_invite": {
        "subject": "Your Kontaa account code",
        "heading": "Confirm your email",
        "intro": (
            "A school administrator is adding this email to a Kontaa staff "
            "account. Share the code below with the administrator to confirm "
            "this address. It can only be used once."
        ),
        "footer_note": (
            "If you were not expecting a Kontaa account, you can ignore this "
            "email."
        ),
    },
    "password_setup": {
        "subject": "Set up your Kontaa password",
        "heading": "Welcome to Kontaa",
        "intro": (
            "Your school added you to Kontaa. Enter the code below in the app "
            "to choose your password. It can only be used once."
        ),
        "footer_note": (
            "If you were not expecting a Kontaa account, you can ignore this "
            "email."
        ),
    },
    "password_reset": {
        "subject": "Reset your Kontaa password",
        "heading": "Reset your password",
        "intro": (
            "Enter the code below in the app to choose a new password. "
            "It can only be used once."
        ),
        "footer_note": (
            "If you did not ask to reset your password, you can ignore this "
            "email; your password stays the same."
        ),
    },
}


def smtp_configured() -> bool:
    return bool(settings.smtp_host and settings.smtp_from)


def delivery_channel() -> str:
    """`email` when a real message can be sent, otherwise `console`."""
    return "email" if smtp_configured() else "console"


def render_code_email(
    *, purpose: str, code: str, minutes: int, recipient_name: str = ""
) -> tuple[str, str, str]:
    """Returns `(subject, html, text)` for a verification code email.

    Pure so the styling can be tested without an SMTP server. The HTML points
    at the logo through a `cid:` reference; [send_otp_code] attaches it.
    """
    copy = _PURPOSES.get(purpose, _PURPOSES["verify_email"])
    name = recipient_name.strip()
    greeting = f"Hello {name}," if name else "Hello,"
    # The name is typed by an administrator, so it must not be able to inject
    # markup into the HTML body.
    html_greeting = f"Hello {html_escape(name)}," if name else "Hello,"
    minute_label = "minute" if minutes == 1 else "minutes"

    subject = copy["subject"]
    html = f"""<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>{subject}</title>
  </head>
  <body style="margin:0;padding:0;background:#f3f6ef;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
           style="background:#f3f6ef;padding:28px 12px;">
      <tr>
        <td align="center">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                 style="max-width:560px;background:#ffffff;border-radius:16px;
                        overflow:hidden;border:1px solid #e4e9dd;">
            <tr>
              <td style="background:#72BA1D;background-image:linear-gradient(135deg,#72BA1D 0%,#548c13 100%);
                         padding:26px 28px;">
                <table role="presentation" cellpadding="0" cellspacing="0">
                  <tr>
                    <td style="vertical-align:middle;">
                      <img src="cid:{LOGO_CID}" width="52" height="52" alt="Kontaa"
                           style="display:block;border-radius:12px;" />
                    </td>
                    <td style="vertical-align:middle;padding-left:14px;">
                      <div style="font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;
                                  font-size:24px;font-weight:800;letter-spacing:3px;
                                  color:#ffffff;">KONTAA</div>
                      <div style="font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;
                                  font-size:11px;letter-spacing:1.4px;text-transform:uppercase;
                                  color:#eaf6d8;padding-top:3px;">
                        Rwanda Schools Stock Management
                      </div>
                    </td>
                  </tr>
                </table>
              </td>
            </tr>
            <tr>
              <td style="padding:34px 32px 30px 32px;
                         font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
                <div style="font-size:20px;font-weight:700;color:#22301a;">
                  {copy["heading"]}
                </div>
                <div style="font-size:15px;line-height:1.65;color:#51604a;padding-top:14px;">
                  {html_greeting}
                </div>
                <div style="font-size:15px;line-height:1.65;color:#51604a;padding-top:8px;">
                  {copy["intro"]}
                </div>
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                       style="margin:26px 0;">
                  <tr>
                    <td align="center"
                        style="background:#f7fbf1;border:1px solid #d9e8c2;
                               border-radius:12px;padding:22px 12px;">
                      <div style="font-family:'Courier New',Courier,monospace;
                                  font-size:34px;font-weight:700;letter-spacing:9px;
                                  color:#2f4f0a;">{code}</div>
                      <div style="font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;
                                  font-size:12px;color:#7b8a70;padding-top:10px;">
                        Expires in {minutes} {minute_label}
                      </div>
                    </td>
                  </tr>
                </table>
                <div style="font-size:13px;line-height:1.6;color:#7b8a70;">
                  {copy["footer_note"]}
                </div>
                <div style="border-top:1px solid #edf1e8;margin-top:26px;padding-top:16px;
                            font-size:12px;line-height:1.6;color:#8a9781;">
                  For your security, never forward this code. Kontaa staff will
                  never ask for it outside the app.
                </div>
              </td>
            </tr>
            <tr>
              <td style="background:#f8faf5;padding:16px 32px;border-top:1px solid #edf1e8;
                         font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;
                         font-size:11px;color:#93a089;text-align:center;">
                Kontaa · Rwanda Schools Stock Management
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>
"""

    text = f"""{copy["heading"]}

{greeting}

{copy["intro"]}

Your code: {code}

It expires in {minutes} {minute_label}.

{copy["footer_note"]}

For your security, never forward this code. Kontaa staff will never ask for it
outside the app.

Kontaa - Rwanda Schools Stock Management
"""

    return subject, html, text


def send_otp_code(
    *,
    email: str,
    code: str,
    ttl_seconds: int,
    purpose: str = "sign_in",
    recipient_name: str = "",
) -> str:
    """Sends [code] to [email]; returns the channel that was used.

    Never raises for a delivery problem: a school that cannot reach its mail
    relay must still be able to sign in, so the caller falls back to logging.
    """
    if not smtp_configured():
        logger.warning(
            "SMTP is not configured; code for %s is %s (valid %ss)",
            email,
            code,
            ttl_seconds,
        )
        return "console"

    minutes = max(1, ttl_seconds // 60)
    subject, html, text = render_code_email(
        purpose=purpose,
        code=code,
        minutes=minutes,
        recipient_name=recipient_name,
    )

    message = MIMEMultipart("related")
    message["Subject"] = subject
    message["From"] = settings.smtp_from
    message["To"] = email

    alternative = MIMEMultipart("alternative")
    alternative.attach(MIMEText(text, "plain"))
    alternative.attach(MIMEText(html, "html"))
    message.attach(alternative)

    # The logo travels with the message, so it renders even when the school
    # server is not reachable from the recipient's mail client.
    try:
        with LOGO_PATH.open("rb") as handle:
            logo = MIMEImage(handle.read(), _subtype="png")
        logo.add_header("Content-ID", f"<{LOGO_CID}>")
        logo.add_header("Content-Disposition", "inline", filename="kontaa-logo.png")
        message.attach(logo)
    except OSError as error:
        logger.warning("Could not attach the Kontaa logo: %s", error)

    try:
        with smtplib.SMTP(
            settings.smtp_host,
            settings.smtp_port,
            timeout=settings.smtp_timeout_seconds,
        ) as client:
            if settings.smtp_starttls:
                client.starttls()
            if settings.smtp_username:
                client.login(settings.smtp_username, settings.smtp_password)
            client.send_message(message)
        logger.info("Sent a %s code to %s", purpose, email)
        return "email"
    except Exception as error:  # noqa: BLE001 - delivery must never break login
        logger.error(
            "Could not send the %s email to %s (%s); falling back to the log",
            purpose,
            email,
            error,
        )
        logger.warning("Code for %s is %s (valid %ss)", email, code, ttl_seconds)
        return "console"
