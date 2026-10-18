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
from email.message import EmailMessage
from email.mime.text import MIMEText
from email.mime.multipart import MIMEMultipart

from ..settings import settings

logger = logging.getLogger(__name__)


def smtp_configured() -> bool:
    return bool(settings.smtp_host and settings.smtp_from)


def delivery_channel() -> str:
    """`email` when a real message can be sent, otherwise `console`."""
    return "email" if smtp_configured() else "console"


def send_otp_code(*, email: str, code: str, ttl_seconds: int) -> str:
    """Sends [code] to [email]; returns the channel that was used.

    Never raises for a delivery problem: a school that cannot reach its mail
    relay must still be able to sign in, so the caller falls back to logging.
    """
    if not smtp_configured():
        logger.warning(
            "SMTP is not configured; OTP for %s is %s (valid %ss)",
            email,
            code,
            ttl_seconds,
        )
        return "console"

    minutes = max(1, ttl_seconds // 60)

    # Create HTML email content with branding
    html_content = f"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Your RSSMS Sign-in Code</title>
        <link href="https://fonts.googleapis.com/css2?family=Poppins:wght@600;800&display=swap" rel="stylesheet">
        <link rel="preconnect" href="https://fonts.googleapis.com">
        <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
        <style>
            body {{
                margin: 0;
                padding: 0;
                font-family: 'Gilroy', 'Poppins', 'Calibri', 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
                background-color: #f8f9fa;
                line-height: 1.6;
            }}
            .container {{
                max-width: 600px;
                margin: 0 auto;
                background-color: #ffffff;
            }}
            .header {{
                background: linear-gradient(135deg, #72BA1D 0%, #5a8f17 100%);
                padding: 30px 20px;
                text-align: center;
            }}
            .logo {{
                font-family: 'Gilroy', 'Poppins', 'Calibri', 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
                font-size: 32px;
                font-weight: 800;
                letter-spacing: 3px;
                margin-bottom: 5px;
            }}
            .logo-k {{ color: #72BA1D; }}
            .logo-a {{ color: #ffffff; }}
            .tagline {{
                color: #e8f5d0;
                font-size: 12px;
                font-weight: 500;
                text-transform: uppercase;
                letter-spacing: 1.5px;
            }}
            .content {{
                padding: 40px 30px;
            }}
            .greeting {{
                color: #2c3e50;
                font-size: 18px;
                font-weight: 600;
                margin-bottom: 20px;
            }}
            .message {{
                color: #4a5568;
                font-size: 15px;
                margin-bottom: 30px;
            }}
            .code-container {{
                background-color: #f7fafc;
                border: 2px solid #72BA1D;
                border-radius: 10px;
                padding: 20px;
                text-align: center;
                margin: 30px 0;
            }}
            .code {{
                color: #2d5a0b;
                font-family: 'Courier New', Courier, monospace;
                font-size: 32px;
                font-weight: 700;
                letter-spacing: 6px;
                padding: 10px 0;
            }}
            .expiry {{
                color: #d69e2e;
                font-size: 13px;
                margin-top: 15px;
                font-weight: 500;
            }}
            .warning {{
                color: #718096;
                font-size: 13px;
                margin-top: 30px;
                font-style: italic;
            }}
            .footer {{
                background-color: #f8f9fa;
                padding: 20px 30px;
                border-top: 1px solid #e2e8f0;
                text-align: center;
            }}
            .footer-text {{
                color: #718096;
                font-size: 12px;
            }}
        </style>
    </head>
    <body>
        <div class="container">
            <div class="header">
                <div class="logo"><span class="logo-k">KONT</span><span class="logo-a">AA</span></div>
                <div class="tagline">Rwandan Schools Stock Management System</div>
            </div>
            <div class="content">
                <div class="greeting">Welcome back!</div>
                <div class="message">
                    You have requested to sign in to RSSMS. Please use the verification code below to complete your sign-in process.
                </div>
                <div class="code-container">
                    <div class="code">{code}</div>
                    <div class="expiry">
                        This code expires in {minutes} minute{'s' if minutes != 1 else ''}
                    </div>
                </div>
                <div class="message">
                    If you did not request this code, you can safely ignore this message.
                </div>
                <div class="warning">
                    For security reasons, never share this code with anyone.
                </div>
            </div>
            <div class="footer">
                <div class="footer-text">
                    &copy; RSSMS - Kontaa. All rights reserved.
                </div>
            </div>
        </div>
    </body>
    </html>
    """

    # Create plain text fallback
    text_content = f"""
    Your RSSMS sign-in code is {code}.

    It expires in {minutes} minute{'s' if minutes != 1 else ''}.

    If you did not ask for this code, ignore this message.

    For security reasons, never share this code with anyone.
    """

    try:
        # Create multipart message
        message = MIMEMultipart("alternative")
        message["Subject"] = "Your RSSMS sign-in code"
        message["From"] = settings.smtp_from
        message["To"] = email

        # Add both plain text and HTML
        text_part = MIMEText(text_content, "plain")
        html_part = MIMEText(html_content, "html")

        message.attach(text_part)
        message.attach(html_part)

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
        logger.info("Sent an OTP code to %s", email)
        return "email"
    except Exception as error:  # noqa: BLE001 - delivery must never break login
        logger.error(
            "Could not send the OTP email to %s (%s); falling back to the log",
            email,
            error,
        )
        logger.warning("OTP for %s is %s (valid %ss)", email, code, ttl_seconds)
        return "console"
