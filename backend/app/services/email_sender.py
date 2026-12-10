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

from . import runtime_config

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
    "admin_setup": {
        "subject": "Set up your Kontaa administrator account",
        "heading": "Set your administrator password",
        "intro": (
            "Use this code to choose the password for the Kontaa control panel. "
            "It can only be used once."
        ),
        "footer_note": "If you did not request setup, you can ignore this email.",
    },
    "admin_login": {
        "subject": "Your Kontaa admin verification code",
        "heading": "Verify your sign-in",
        "intro": (
            "Use this code to finish signing in to the Kontaa control panel. "
            "It can only be used once."
        ),
        "footer_note": "If you did not try to sign in, you can ignore this email.",
    },
    "admin_invite": {
        "subject": "Your Kontaa control panel invitation",
        "heading": "You are invited to Kontaa",
        "intro": (
            "A Kontaa administrator invited you to the control panel. Use this "
            "code to accept the invitation and set your password."
        ),
        "footer_note": (
            "If you were not expecting a control panel invitation, you can ignore this email."
        ),
    },
}


def smtp_configured() -> bool:
    return runtime_config.effective_smtp().configured


def delivery_channel() -> str:
    """`email` when a real message can be sent, otherwise `console`."""
    return "email" if smtp_configured() else "console"


def _deliver(*, email: str, subject: str, html: str, text: str, kind: str) -> bool:
    """Sends one HTML/text message with the logo attached.

    Returns False on any delivery problem; callers decide how to fall back.
    """
    smtp = runtime_config.effective_smtp()
    message = MIMEMultipart("related")
    message["Subject"] = subject
    message["From"] = smtp.sender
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
            smtp.host,
            smtp.port,
            timeout=smtp.timeout_seconds,
        ) as client:
            if smtp.starttls:
                client.starttls()
            if smtp.username:
                client.login(smtp.username, smtp.password)
            client.send_message(message)
        return True
    except Exception as error:  # noqa: BLE001 - delivery must never break the flow
        logger.error("Could not send the %s email to %s (%s)", kind, email, error)
        return False


def _render_shell(
    *,
    subject: str,
    heading: str,
    greeting_html: str,
    intro_html: str,
    content_html: str,
    footer_note: str,
    security_note: str = (
        "For your security, never forward this code. Kontaa staff will "
        "never ask for it outside the app."
    ),
) -> str:
    """The branded frame every Kontaa email shares.

    The pieces passed in are already-safe HTML: copy written by us, or values
    escaped by the caller.
    """
    return f"""<!DOCTYPE html>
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
                  {heading}
                </div>
                <div style="font-size:15px;line-height:1.65;color:#51604a;padding-top:14px;">
                  {greeting_html}
                </div>
                <div style="font-size:15px;line-height:1.65;color:#51604a;padding-top:8px;">
                  {intro_html}
                </div>
                {content_html}
                <div style="font-size:13px;line-height:1.6;color:#7b8a70;">
                  {footer_note}
                </div>
                <div style="border-top:1px solid #edf1e8;margin-top:26px;padding-top:16px;
                            font-size:12px;line-height:1.6;color:#8a9781;">
                  {security_note}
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


def render_code_email(
    *,
    purpose: str,
    code: str,
    minutes: int,
    recipient_name: str = "",
    action_url: str = "",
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
    action_html = ""
    if action_url:
        safe_url = html_escape(action_url, quote=True)
        action_html = (
            '<p style="font-size:14px;line-height:1.6;color:#51604a;">'
            "Accept the invitation and set your password: "
            f'<a href="{safe_url}">Open the invitation</a></p>'
        )
    html = _render_shell(
        subject=subject,
        heading=copy["heading"],
        greeting_html=html_greeting,
        intro_html=copy["intro"],
        content_html=f"""{action_html}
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
                </table>""",
        footer_note=copy["footer_note"],
    )

    action_text = f"\nAccept the invitation and set your password: {action_url}\n" if action_url else ""
    text = f"""{copy["heading"]}

{greeting}

{copy["intro"]}

Your code: {code}

It expires in {minutes} {minute_label}.
{action_text}

{copy["footer_note"]}

For your security, never forward this code. Kontaa staff will never ask for it
outside the app.

Kontaa - Rwanda Schools Stock Management
"""

    return subject, html, text


def render_licence_email(
    *,
    school_name: str,
    codes: list[str],
    plan: str = "",
    expires_on: str = "",
    recipient_name: str = "",
    context: str = "payment",
) -> tuple[str, str, str]:
    """Returns `(subject, html, text)` for a licence activation email.

    [codes] are the single-use codes a school types under Settings → Licence.
    A new licence for several seats has one code per computer, so they are
    listed with their computer number instead of one large code block.
    """
    school = school_name.strip()
    name = recipient_name.strip()
    greeting = f"Hello {name}," if name else "Hello,"
    html_greeting = f"Hello {html_escape(name)}," if name else "Hello,"
    clean_codes = [code.strip() for code in codes if code.strip()]
    computer_label = [f"Computer {index}" for index in range(1, len(clean_codes) + 1)]

    plural = len(clean_codes) > 1
    subject = (
        "Your Kontaa activation codes"
        if plural
        else "Your Kontaa activation code"
    )
    heading = "Your licence is ready"

    opener = (
        f"A Kontaa licence has been issued for {school or 'your school'}."
        if context == "issued"
        else f"Your payment for {school or 'your school'} is confirmed."
    )
    html_opener = (
        f"A Kontaa licence has been issued for {html_escape(school or 'your school')}."
        if context == "issued"
        else f"Your payment for {html_escape(school or 'your school')} is confirmed."
    )
    if plural:
        intro = (
            f"{opener} Give each computer its own code below, then enter it in "
            "Kontaa under Settings → Licence. Each code works once."
        )
        html_intro = (
            f"{html_opener} Give each computer its own code below, then enter it in "
            "Kontaa under Settings → Licence. Each code works once."
        )
    else:
        intro = (
            f"{opener} Enter the code below in Kontaa under Settings → Licence. "
            "It works once."
        )
        html_intro = (
            f"{html_opener} Enter the code below in Kontaa under Settings → Licence. "
            "It works once."
        )

    if plural:
        rows = "".join(
            f"""
                  <tr>
                    <td style="padding:10px 12px;border-bottom:1px solid #e4edda;
                               font-size:13px;color:#7b8a70;">{html_escape(label)}</td>
                    <td align="right" style="padding:10px 12px;border-bottom:1px solid #e4edda;
                               font-family:'Courier New',Courier,monospace;
                               font-size:20px;font-weight:700;letter-spacing:5px;
                               color:#2f4f0a;">{html_escape(code)}</td>
                  </tr>"""
            for label, code in zip(computer_label, clean_codes)
        )
        codes_html = f"""
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                       style="margin:24px 0 10px;background:#f7fbf1;
                              border:1px solid #d9e8c2;border-radius:12px;">
                  {rows}
                </table>"""
    else:
        code = clean_codes[0] if clean_codes else ""
        codes_html = f"""
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                       style="margin:26px 0;">
                  <tr>
                    <td align="center"
                        style="background:#f7fbf1;border:1px solid #d9e8c2;
                               border-radius:12px;padding:22px 12px;">
                      <div style="font-family:'Courier New',Courier,monospace;
                                  font-size:34px;font-weight:700;letter-spacing:9px;
                                  color:#2f4f0a;">{html_escape(code)}</div>
                      <div style="font-family:'Segoe UI',Roboto,Helvetica,Arial,sans-serif;
                                  font-size:12px;color:#7b8a70;padding-top:10px;">
                        Single-use activation code
                      </div>
                    </td>
                  </tr>
                </table>"""

    details = ""
    if plan.strip() or expires_on.strip():
        detail_rows = []
        if plan.strip():
            detail_rows.append(("Plan", plan.strip()))
        if expires_on.strip():
            detail_rows.append(("Valid until", expires_on.strip()))
        detail_html = "".join(
            f"""
                  <tr>
                    <td style="padding:8px 0;font-size:13px;color:#7b8a70;">{html_escape(label)}</td>
                    <td align="right" style="padding:8px 0;font-size:14px;
                               color:#22301a;">{html_escape(value)}</td>
                  </tr>"""
            for label, value in detail_rows
        )
        details = f"""
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                       style="margin:8px 0 20px;">
                  {detail_html}
                </table>"""

    html = _render_shell(
        subject=subject,
        heading=heading,
        greeting_html=html_greeting,
        intro_html=html_intro,
        content_html=codes_html + details,
        footer_note=(
            "Keep this email. The codes are shown once; a lost code has to be "
            "reissued from the licensing server."
            if plural
            else "Keep this email. The code is shown once; a lost code has to "
            "be reissued from the licensing server."
        ),
    )

    text_codes = (
        "\n".join(
            f"{label}: {code}" for label, code in zip(computer_label, clean_codes)
        )
        if plural
        else f"Code: {clean_codes[0] if clean_codes else ''}"
    )
    text_details = ""
    if plan.strip():
        text_details += f"\nPlan: {plan.strip()}"
    if expires_on.strip():
        text_details += f"\nValid until: {expires_on.strip()}"
    text_note = (
        "Keep this email. The codes are shown once; a lost code has to be "
        "reissued from the licensing server."
        if plural
        else "Keep this email. The code is shown once; a lost code has to be "
        "reissued from the licensing server."
    )
    text = f"""{heading}

{greeting}

{intro}

{text_codes}
{text_details}

{text_note}

For your security, never forward this code. Kontaa staff will never ask for it
outside the app.

Kontaa - Rwanda Schools Stock Management
"""

    return subject, html, text


def render_licence_receipt(
    *,
    school_name: str,
    plan: str = "",
    expires_on: str = "",
    recipient_name: str = "",
    renewed: bool = False,
) -> tuple[str, str, str]:
    """Returns `(subject, html, text)` for a 1.7+ licence receipt.

    There is no code: the computer that paid checks in and activates itself.
    The email confirms the payment and leaves a record of the plan and term.
    """
    school = school_name.strip()
    name = recipient_name.strip()
    greeting = f"Hello {name}," if name else "Hello,"
    html_greeting = f"Hello {html_escape(name)}," if name else "Hello,"
    subject = "Your Kontaa licence is active"
    heading = "Your licence is active"
    verb = "extended" if renewed else "activated"
    intro = (
        f"Your payment for {school or 'your school'} is confirmed. The licence "
        f"has been {verb} and this computer turns on automatically. There is no "
        "code to type: open Kontaa and keep working."
    )
    html_intro = (
        f"Your payment for {html_escape(school or 'your school')} is confirmed. "
        f"The licence has been {verb} and this computer turns on automatically. "
        "There is no code to type: open Kontaa and keep working."
    )
    details = ""
    if plan.strip() or expires_on.strip():
        rows = []
        if plan.strip():
            rows.append(("Plan", plan.strip()))
        if expires_on.strip():
            rows.append(("Valid until", expires_on.strip()))
        rows_html = "".join(
            f"""
                  <tr>
                    <td style="padding:8px 0;font-size:13px;color:#7b8a70;">{html_escape(label)}</td>
                    <td align="right" style="padding:8px 0;font-size:14px;
                               color:#22301a;">{html_escape(value)}</td>
                  </tr>"""
            for label, value in rows
        )
        details = f"""
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0"
                       style="margin:18px 0 20px;">
                  {rows_html}
                </table>"""
    html = _render_shell(
        subject=subject,
        heading=heading,
        greeting_html=html_greeting,
        intro_html=html_intro,
        content_html=details,
        footer_note=(
            "Keep this email as your payment record. If another computer needs "
            "the licence, an administrator can add it from the panel."
        ),
        security_note=(
            "You are receiving this because a licence payment was confirmed for "
            "your school."
        ),
    )
    text_details = ""
    if plan.strip():
        text_details += f"\nPlan: {plan.strip()}"
    if expires_on.strip():
        text_details += f"\nValid until: {expires_on.strip()}"
    text = f"""{heading}

{greeting}

{intro}
{text_details}

Keep this email as your payment record. If another computer needs the licence,
an administrator can add it from the panel.

Kontaa - Rwanda Schools Stock Management
"""
    return subject, html, text


def send_licence_email(
    *,
    email: str,
    school_name: str,
    codes: list[str],
    plan: str = "",
    expires_on: str = "",
    recipient_name: str = "",
    context: str = "payment",
) -> str:
    """Emails the activation code(s) a school has just been issued.

    Never raises: a payment or an admin issue must complete even when the mail
    relay is down. Returns the channel used (`email`, `console`, or `skipped`).
    """
    address = (email or "").strip().lower()
    clean_codes = [code.strip() for code in codes if code and code.strip()]
    if not address or not clean_codes:
        return "skipped"
    if not smtp_configured():
        logger.warning(
            "SMTP is not configured; licence codes for %s are %s",
            address,
            ", ".join(clean_codes),
        )
        return "console"

    subject, html, text = render_licence_email(
        school_name=school_name,
        codes=clean_codes,
        plan=plan,
        expires_on=expires_on,
        recipient_name=recipient_name,
        context=context,
    )
    if _deliver(
        email=address,
        subject=subject,
        html=html,
        text=text,
        kind="licence",
    ):
        logger.info("Sent licence codes to %s", address)
        return "email"
    logger.warning(
        "Licence codes for %s are %s", address, ", ".join(clean_codes)
    )
    return "console"


def send_licence_receipt(
    *,
    email: str,
    school_name: str,
    plan: str = "",
    expires_on: str = "",
    recipient_name: str = "",
    renewed: bool = False,
) -> str:
    """Emails a payment receipt for a licence that activates without a code."""
    address = (email or "").strip().lower()
    if not address:
        return "skipped"
    if not smtp_configured():
        logger.warning("SMTP is not configured; no licence receipt for %s", address)
        return "console"
    subject, html, text = render_licence_receipt(
        school_name=school_name,
        plan=plan,
        expires_on=expires_on,
        recipient_name=recipient_name,
        renewed=renewed,
    )
    if _deliver(email=address, subject=subject, html=html, text=text, kind="licence"):
        logger.info("Sent licence receipt to %s", address)
        return "email"
    return "console"


def send_otp_code(
    *,
    email: str,
    code: str,
    ttl_seconds: int,
    purpose: str = "sign_in",
    recipient_name: str = "",
    allow_console_fallback: bool = True,
    action_url: str = "",
) -> str:
    """Sends [code] to [email]; returns the channel that was used.

    Never raises for a delivery problem: a school that cannot reach its mail
    relay must still be able to sign in, so the caller falls back to logging.
    """
    if not smtp_configured():
        if not allow_console_fallback:
            return "unavailable"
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
        action_url=action_url,
    )

    if _deliver(
        email=email,
        subject=subject,
        html=html,
        text=text,
        kind=f"{purpose} code",
    ):
        logger.info("Sent a %s code to %s", purpose, email)
        return "email"
    if not allow_console_fallback:
        return "unavailable"
    logger.warning("Code for %s is %s (valid %ss)", email, code, ttl_seconds)
    return "console"
