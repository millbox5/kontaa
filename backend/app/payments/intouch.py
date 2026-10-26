"""InTouchPay mobile money gateway (HTTP interface).

Implements "Receiving payment" from InTouch's HTTP API document:

1. ``requestpayment`` is a form POST. InTouchPay answers ``Pending``
   (response code ``1000``) and pushes a USSD prompt to the payer's phone.
2. When the payer confirms with their PIN, InTouchPay POSTs the result to our
   callback URL as ``{"jsonpayload": {...}}``. Code ``01`` means success.
3. We answer the callback with ``{"message": "success", "success": true,
   "request_id": ...}``.

The callback carries no signature, so it is only trusted when it names a
payment this server created and carries that payment's secret URL token.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

import httpx

from app.settings import settings

#: Response codes from the InTouchPay document, section 2.9.
RESPONSE_CODES: dict[str, str] = {
    "1000": "Pending",
    "01": "Successful",
    "0002": "Missing username information",
    "0003": "Missing password information",
    "0004": "Missing date information",
    "0005": "Invalid password",
    "0006": "User does not have an InTouchPay account",
    "0007": "No such user",
    "0008": "Failed to authenticate",
    "2100": "Amount should be greater than 0",
    "2200": "Amount below minimum",
    "2300": "Amount above maximum",
    "2400": "Duplicate transaction ID",
    "2500": "Route not found",
    "2600": "Operation not allowed",
    "2700": "Failed to complete transaction",
    "1005": "Failed due to insufficient funds",
    "1002": "Mobile number not registered on mobile money",
    "1008": "General failure",
    "1200": "Invalid number",
    "1100": "Number not supported on this mobile money network",
    "1300": "Failed to complete transaction, unknown exception",
}

PENDING = "1000"
SUCCESS = "01"

#: Messages a school can act on, for the codes caused by the payer.
PAYER_MESSAGES: dict[str, str] = {
    "1005": "The mobile money balance is too low for this payment.",
    "1002": "This number is not registered for mobile money.",
    "1200": "That phone number is not valid.",
    "1100": "This number's network is not supported. Use MTN or Airtel.",
}


def timestamp(now: datetime | None = None) -> str:
    """UTC time as ``yyyymmddhhmmss``, as the gateway expects."""
    value = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    return value.strftime("%Y%m%d%H%M%S")


def request_password(
    username: str, account_no: str, partner_password: str, stamp: str
) -> str:
    """SHA-256 hex digest of username + accountno + partnerpassword + timestamp."""
    raw = f"{username}{account_no}{partner_password}{stamp}"
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


_RW_MOBILE = re.compile(r"^2507[2389]\d{7}$")


def normalize_phone(value: str) -> str:
    """Turns 078…, +25078… or 25078… into ``25078…``, or raises ValueError.

    Only Rwandan MTN (078, 079) and Airtel (072, 073) mobile numbers are
    accepted, because those are the networks behind the gateway.
    """
    digits = re.sub(r"\D", "", value or "")
    if digits.startswith("0") and len(digits) == 10:
        digits = "250" + digits[1:]
    elif len(digits) == 9 and digits.startswith("7"):
        digits = "250" + digits
    if not _RW_MOBILE.match(digits):
        raise ValueError(
            "Enter an MTN or Airtel Rwanda number, for example 078 123 4567."
        )
    return digits


@dataclass(frozen=True)
class RequestResult:
    """InTouchPay's immediate answer to a payment request."""

    accepted: bool
    code: str
    message: str
    provider_txn_id: str = ""


@dataclass(frozen=True)
class CallbackResult:
    """A payment result posted to our callback URL."""

    request_txn_id: str
    provider_txn_id: str
    code: str
    status: str
    message: str
    reference: str

    @property
    def succeeded(self) -> bool:
        return self.code == SUCCESS or self.status.lower().startswith("success")

    @property
    def still_pending(self) -> bool:
        return self.code == PENDING


def parse_callback(body: Any) -> CallbackResult:
    """Reads the callback body, tolerating the shapes InTouchPay has used.

    The document shows ``{"jsonpayload": {...}}``. In practice the payload
    also arrives as a JSON *string* inside ``jsonpayload``, or flat. All three
    are accepted.
    """
    data: Any = body
    if isinstance(data, dict) and isinstance(data.get("jsonpayload"), str):
        try:
            data = {"jsonpayload": json.loads(data["jsonpayload"])}
        except ValueError:
            pass
    if isinstance(data, dict) and isinstance(data.get("jsonpayload"), dict):
        data = data["jsonpayload"]
    if not isinstance(data, dict):
        raise ValueError("The callback body is not a JSON object.")

    def field(*names: str) -> str:
        for name in names:
            value = data.get(name)
            if value is not None and str(value).strip():
                return str(value).strip()
        return ""

    request_id = field("requesttransactionid", "request_transaction_id")
    if not request_id:
        raise ValueError("The callback does not name a transaction.")
    return CallbackResult(
        request_txn_id=request_id,
        provider_txn_id=field("transactionid", "transaction_id"),
        code=field("responsecode", "response_code"),
        status=field("status"),
        message=field("statusdesc", "message"),
        reference=field("referenceno", "referenceid", "reference"),
    )


@dataclass(frozen=True)
class StatusResult:
    """InTouchPay's answer to "what happened to this payment?"."""

    state: str  # paid | failed | pending | unknown
    code: str
    message: str
    provider_txn_id: str = ""
    reference: str = ""


# Codes that mean the payer or the network refused for good.
FINAL_FAILURES = {
    "1005", "1002", "1200", "1100", "2700", "1300", "1008", "2600",
}


def classify(code: str, status: str) -> str:
    """paid, failed, pending or unknown, from a response code and status text."""
    code = (code or "").strip()
    text = (status or "").strip().lower()
    if code == SUCCESS or text.startswith("success"):
        return "paid"
    if code == PENDING or text.startswith("pending"):
        return "pending"
    if code in FINAL_FAILURES or text.startswith("fail"):
        return "failed"
    return "unknown"


class InTouchPayClient:
    """Sends payment requests to InTouchPay."""

    def __init__(
        self,
        *,
        base_url: str | None = None,
        username: str | None = None,
        account_no: str | None = None,
        partner_password: str | None = None,
        timeout: float | None = None,
        transport: httpx.BaseTransport | None = None,
    ) -> None:
        self.base_url = (base_url or settings.intouch_base_url).rstrip("/")
        self.username = username if username is not None else settings.intouch_username
        self.account_no = (
            account_no if account_no is not None else settings.intouch_account_no
        )
        self.partner_password = (
            partner_password
            if partner_password is not None
            else settings.intouch_partner_password
        )
        self.timeout = timeout or settings.intouch_timeout_seconds
        self._transport = transport

    @property
    def configured(self) -> bool:
        return bool(self.username and self.account_no and self.partner_password)

    def transaction_status(
        self,
        *,
        request_txn_id: str,
        provider_txn_id: str = "",
        now: datetime | None = None,
    ) -> StatusResult:
        """Asks InTouchPay what happened to a payment (``gettransactionstatus``).

        Used whenever a callback is missing or doubtful: the gateway's own
        answer is what marks a payment paid.
        """
        if not self.configured:
            return StatusResult("unknown", "config", "Gateway not configured.")
        stamp = timestamp(now)
        form = {
            "username": self.username,
            "timestamp": stamp,
            "requesttransactionid": request_txn_id,
            "transactionid": provider_txn_id or "",
            "password": request_password(
                self.username, self.account_no, self.partner_password, stamp
            ),
        }
        url = f"{self.base_url}/gettransactionstatus/"
        payload: Any = None
        try:
            with httpx.Client(timeout=self.timeout, transport=self._transport) as http:
                # The document describes form posts; client libraries send
                # JSON. Try the documented form first, then JSON if the reply
                # is not an answer about the transaction.
                for attempt in ("form", "json"):
                    response = (
                        http.post(url, data=form)
                        if attempt == "form"
                        else http.post(url, json=form)
                    )
                    try:
                        payload = response.json()
                    except ValueError:
                        payload = None
                    if isinstance(payload, dict) and (
                        "responsecode" in payload or "status" in payload
                        or isinstance(payload.get("jsonpayload"), dict)
                    ):
                        break
        except httpx.HTTPError as exc:
            return StatusResult("unknown", "network", f"Gateway unreachable: {exc}")
        if not isinstance(payload, dict):
            return StatusResult("unknown", "bad_response", "Unexpected gateway reply.")
        if isinstance(payload.get("jsonpayload"), dict):
            payload = payload["jsonpayload"]
        code = str(payload.get("responsecode", "")).strip()
        status = str(payload.get("status") or "").strip()
        return StatusResult(
            state=classify(code, status),
            code=code,
            message=str(
                payload.get("message") or payload.get("statusdesc") or status
            ).strip(),
            provider_txn_id=str(payload.get("transactionid") or ""),
            reference=str(payload.get("referenceno") or payload.get("referenceid") or ""),
        )

    def request_payment(
        self,
        *,
        amount: int,
        phone: str,
        request_txn_id: str,
        callback_url: str,
        now: datetime | None = None,
    ) -> RequestResult:
        if not self.configured:
            return RequestResult(
                accepted=False,
                code="config",
                message="Mobile money payments are not set up on the server yet.",
            )
        stamp = timestamp(now)
        form = {
            "username": self.username,
            "timestamp": stamp,
            "amount": str(int(amount)),
            "password": request_password(
                self.username, self.account_no, self.partner_password, stamp
            ),
            # The document's example says `mobilephone`, its table says
            # `mobilephoneno`. Send both so either reading works.
            "mobilephone": phone,
            "mobilephoneno": phone,
            "requesttransactionid": request_txn_id,
            "accountno": self.account_no,
            "callbackurl": callback_url,
        }
        try:
            with httpx.Client(timeout=self.timeout, transport=self._transport) as http:
                response = http.post(f"{self.base_url}/requestpayment/", data=form)
            payload = response.json()
        except (httpx.HTTPError, ValueError) as exc:
            return RequestResult(
                accepted=False,
                code="network",
                message=f"Could not reach the payment gateway: {exc}",
            )
        if not isinstance(payload, dict):
            return RequestResult(False, "bad_response", "Unexpected gateway reply.")

        code = str(payload.get("responsecode", "")).strip()
        message = str(payload.get("message") or RESPONSE_CODES.get(code, "")).strip()
        accepted = code == PENDING or (
            payload.get("success") is True and code in ("", PENDING, SUCCESS)
        )
        return RequestResult(
            accepted=accepted,
            code=code,
            message=PAYER_MESSAGES.get(code, message or "Payment request failed."),
            provider_txn_id=str(payload.get("transactionid") or ""),
        )
