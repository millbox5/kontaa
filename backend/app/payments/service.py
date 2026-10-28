"""Licence payments: checkout, InTouchPay callback, fulfilment and coupons.

Flow
----
1. ``checkout`` prices the order, stores a pending payment and asks InTouchPay
   to push a USSD prompt to the payer's phone. The app gets back a payment id
   and a secret poll token.
2. InTouchPay posts the result to ``/api/v1/payments/intouch/callback/<token>``.
   ``handle_callback`` checks the token against the payment it names, then
   marks it paid or failed.
3. A paid payment is fulfilled once: a new licence is issued (its activation
   code is kept for the paying device), or the existing licence is extended.
4. The app polls ``status`` with its poll token. When the payment is paid, a
   new purchase returns the activation code and the app activates it through
   the normal, signature-checked path; a renewal tells the app to check in.

Fulfilment is idempotent and retried on every status poll, so a crash between
"paid" and "licence issued" heals itself.
"""

from __future__ import annotations

import calendar
import logging
import hashlib
import hmac
import re
import secrets
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from typing import Any

from app import db, pocketbase
from app.licensing.activation import ActivationService
from app.licensing.service import LicenceService
from app.licensing.store import new_id
from app.licensing.tokens import iso, refresh_hash
from app.payments import intouch
from app.payments.config import effective_mode
from app.payments.intouch import InTouchPayClient
from app.payments.plans import Plan, PlanError, PlanStore
from app.payments.pricing import (
    PricingError,
    Quote,
    coupon_problem,
    normalize_coupon,
    quote,
)
from app.services import email_sender
from app.settings import settings


log = logging.getLogger(__name__)


class PaymentError(Exception):
    """A refusal with a message the school can read."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def _hash(value: str) -> str:
    return hashlib.sha256((value or "").encode("utf-8")).hexdigest()


def add_months(value: datetime, months: int) -> datetime:
    """Same day [months] later, clamped to the end of shorter months."""
    month_index = value.month - 1 + months
    year = value.year + month_index // 12
    month = month_index % 12 + 1
    day = min(value.day, calendar.monthrange(year, month)[1])
    return value.replace(year=year, month=month, day=day)


def _request_txn_id() -> str:
    # Digits only: the gateway calls it a string, but its examples are numeric
    # and digits are the safest common ground. Never a leading zero: a gateway
    # that reads the id as a number would drop it and the callback would name
    # a payment we cannot find.
    return secrets.choice("123456789") + "".join(
        secrets.choice("0123456789") for _ in range(15)
    )


#: How often one payment is re-checked with InTouchPay.
CHECK_EVERY = timedelta(seconds=15)


def uses_automatic_activation(app_version: str | None) -> bool:
    """1.7+ activates by check-in, so an emailed activation code is only noise."""
    head = (app_version or "").split("+", 1)[0].split("-", 1)[0]
    numbers = [int(part) for part in re.findall(r"\d+", head)[:3]]
    numbers += [0] * (3 - len(numbers))
    return tuple(numbers) >= (1, 7, 0)


class PaymentService:
    def __init__(
        self,
        *,
        licences: LicenceService | None = None,
        gateway: InTouchPayClient | None = None,
        clock=None,
        mode: str | None = None,
    ) -> None:
        self.licences = licences or LicenceService()
        self.gateway = gateway or InTouchPayClient()
        self._clock = clock or db.now_utc
        self.mode = (mode or effective_mode()).lower()
        self.plans = PlanStore()

    def now(self) -> datetime:
        value = self._clock()
        return (
            value.astimezone(timezone.utc)
            if value.tzinfo
            else value.replace(tzinfo=timezone.utc)
        )

    # ---------------------------------------------------------------- quote
    def _find_coupon(self, conn: Any, code: str, *, for_update: bool = False):
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM coupons WHERE code=%s" + (" FOR UPDATE" if for_update else ""),
                (code,),
            )
            row = cur.fetchone()
        if row is None:
            return None
        for key in ("valid_from", "valid_until", "created_at", "updated_at"):
            row[key] = db._aware(row.get(key))
        return row

    def plan_for_school(self, school_code: str | None) -> Plan:
        """The plan a school is on, for pricing its renewal in the app.

        A school with no licence yet sees the default plan. The caller falls
        back to the default if the database cannot be read.
        """
        code = (school_code or "").strip()
        if not code:
            return self.plans.default()
        with db.connection() as conn:
            licence = self.licences.store.latest_licence_for_school(conn, code)
        own = self.plans.get((licence or {}).get("plan_code"))
        if own is not None and own.active:
            return own
        return self.plans.default()

    def _plan(self, plan_code: str | None, licence_id: str | None = None) -> Plan:
        """The plan being paid for.

        An explicitly chosen plan always wins, including when the school is
        renewing: the app shows that plan's price and must charge the same. A
        renewal that names no plan stays on the licence's own plan, so older
        app builds keep their existing terms.
        """
        try:
            if (plan_code or "").strip():
                return self.plans.for_purchase(plan_code)
            if licence_id:
                with db.connection() as conn:
                    licence = self.licences.store.get_licence(conn, licence_id)
                own = self.plans.get((licence or {}).get("plan_code"))
                if own is not None and own.active:
                    return own
                return self.plans.default()
            return self.plans.for_purchase(None)
        except PlanError as exc:
            raise PaymentError(str(exc)) from exc

    def quote(
        self,
        months: int,
        coupon_code: str | None = None,
        plan_code: str | None = None,
        *,
        plan: Plan | None = None,
    ) -> Quote:
        if plan is None:
            plan = self._plan(plan_code)
        code = normalize_coupon(coupon_code)
        coupon = None
        if code:
            with db.connection() as conn:
                coupon = self._find_coupon(conn, code)
            problem = coupon_problem(coupon, self.now())
            if problem:
                raise PaymentError(problem)
        try:
            return quote(months, coupon, plan)
        except PricingError as exc:
            raise PaymentError(str(exc)) from exc

    # ------------------------------------------------------------- checkout
    def checkout(
        self,
        *,
        school_code: str,
        school_name: str,
        phone: str,
        months: int,
        coupon_code: str | None = None,
        refresh_token: str | None = None,
        install_id: str = "",
        device_fingerprint: str = "",
        machine_id: str = "",
        device_name: str = "",
        app_version: str = "",
        public_base_url: str | None = None,
        plan_code: str | None = None,
        email: str = "",
    ) -> dict[str, Any]:
        school_code = (school_code or "").strip()
        school_name = (school_name or "").strip()
        if not school_code or not school_name:
            raise PaymentError("Finish the school details before paying.")
        fingerprint = (device_fingerprint or machine_id or "").strip()
        if not fingerprint:
            raise PaymentError("This computer could not be identified.")
        try:
            msisdn = intouch.normalize_phone(phone)
        except ValueError as exc:
            raise PaymentError(str(exc)) from exc

        kind, licence_id, had_session = self._renewal_target(
            refresh_token, school_code
        )
        plan = self._plan(plan_code, licence_id if kind == "renewal" else None)
        priced = self.quote(months, coupon_code, plan=plan)

        callback_base = (public_base_url or settings.public_base_url or "").rstrip("/")
        if priced.amount > 0 and self.mode == "live" and not callback_base:
            raise PaymentError(
                "Mobile money payments are not set up on the server yet.", 503
            )

        payment_id = new_id()
        request_txn_id = _request_txn_id()
        callback_token = secrets.token_urlsafe(32)
        poll_token = secrets.token_urlsafe(32)
        now = self.now()
        naive = db._to_naive_utc(now)

        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO payments (
                        id, request_txn_id, callback_hash, poll_hash, kind, status,
                        school_code, school_name, phone, contact_email, had_session,
                        months, unit_price, subtotal,
                        coupon_id, coupon_code, discount_percent, discount, amount,
                        currency, licence_id, install_id, device_fingerprint,
                        machine_id, device_name, app_version, created_at, updated_at,
                        plan_code, seats
                    ) VALUES (%s,%s,%s,%s,%s,'pending',%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,
                              %s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                    """,
                    (
                        payment_id,
                        request_txn_id,
                        _hash(callback_token),
                        _hash(poll_token),
                        kind,
                        school_code[:64],
                        school_name[:255],
                        msisdn,
                        (email or "").strip().lower()[:255],
                        1 if had_session else 0,
                        priced.months,
                        priced.unit_price,
                        priced.subtotal,
                        priced.coupon_id,
                        priced.coupon_code,
                        priced.discount_percent,
                        priced.discount,
                        priced.amount,
                        priced.currency,
                        licence_id,
                        (install_id or "")[:64],
                        fingerprint[:128],
                        (machine_id or "")[:128],
                        (device_name or "")[:191],
                        (app_version or "")[:64],
                        naive,
                        naive,
                        plan.code,
                        plan.seats,
                    ),
                )

        message = "Approve the payment on your phone."
        if priced.amount == 0:
            # A 100% coupon: nothing to collect.
            self._mark_paid(payment_id, provider_ref="coupon", message="Free with coupon")
            message = "Covered by your coupon."
        elif self.mode == "live":
            callback_url = (
                f"{callback_base}/api/v1/payments/intouch/callback/{callback_token}"
            )
            result = self.gateway.request_payment(
                amount=priced.amount,
                phone=msisdn,
                request_txn_id=request_txn_id,
                callback_url=callback_url,
                now=now,
            )
            self._update(
                payment_id,
                provider_txn_id=result.provider_txn_id or None,
                provider_code=result.code[:16] or None,
                provider_message=result.message[:255],
            )
            if not result.accepted:
                self._update(payment_id, status="failed")
                raise PaymentError(result.message)
            message = (
                "Check your phone and enter your mobile money PIN. If no prompt "
                "appears, dial *182*7*1# (MTN) to approve it."
            )

        state = self.status(payment_id, poll_token)
        state.update(
            {
                "pollToken": poll_token,
                "message": state.get("message") or message,
                "quote": priced.to_json(),
            }
        )
        if state.get("status") == "pending":
            state["message"] = message
        return state

    def _renewal_target(
        self, refresh_token: str | None, school_code: str
    ) -> tuple[str, str | None, bool]:
        """A renewal when the school already has a licence, so paying adds to
        it instead of starting a second one from today.

        The licence this device is signed in to wins; otherwise the school's
        licence that runs longest (a reinstalled computer, or one whose session
        lapsed, still renews the school's licence). The last value says whether
        this install held a valid session, so fulfilment knows whether it can
        skip issuing a fresh code.
        """
        with db.connection() as conn:
            if refresh_token:
                session = self.licences.store.find_session(
                    conn, refresh_hash(refresh_token)
                )
                if session and session.get("status") == "active":
                    licence = self.licences.store.get_licence(conn, session["licence_id"])
                    if (
                        licence
                        and licence.get("status") != "revoked"
                        and (licence.get("school_code") or "") == school_code
                    ):
                        return "renewal", licence["licence_id"], True
            licence = self.licences.store.latest_licence_for_school(conn, school_code)
        if licence:
            return "renewal", licence["licence_id"], False
        return "new", None, False

    # ------------------------------------------------------------- callback
    def handle_callback(self, token: str, body: Any) -> dict[str, Any]:
        """Handles InTouchPay's result for one payment.

        Always answers with the acknowledgement InTouchPay expects: a refusal
        only makes the gateway retry, and nothing is decided on its say-so
        anyway. A callback carrying the payment's secret is trusted for a
        success; otherwise, and in every case, the gateway's own status is
        asked before anything changes.
        """
        result = intouch.parse_callback(body)
        ack = {"message": "success", "success": True, "request_id": result.request_txn_id}
        with db.connection() as conn:
            payment = self._payment_by_request(conn, result.request_txn_id)
        if payment is None:
            log.warning("Callback for unknown payment %s", result.request_txn_id)
            return ack
        trusted = hmac.compare_digest(payment["callback_hash"], _hash(token))
        if not trusted:
            log.warning("Callback for %s without its secret; verifying", payment["id"])
        self.verify(payment["id"], hint=result if trusted else None, force=True)
        return ack

    def verify(
        self,
        payment_id: str,
        *,
        hint: "intouch.CallbackResult | None" = None,
        force: bool = False,
    ) -> str:
        """Settles a payment that is not yet paid. Returns its status after.

        Paid when InTouchPay's status says so, or when a trusted callback
        reported success. Marked failed only when it is still pending and the
        gateway gives a final refusal. Never turns a paid payment back.
        """
        payment = self._load(payment_id)
        if payment is None:
            return "missing"
        status = payment["status"]
        if status == "paid":
            self.fulfil(payment_id)
            return "paid"
        if status not in ("pending", "expired", "failed"):
            return status

        verdict = "unknown"
        gateway: intouch.StatusResult | None = None
        now = self.now()
        last = db._aware(payment.get("last_checked_at"))
        if (
            self.mode == "live"
            and self.gateway.configured
            and (force or last is None or now - last >= CHECK_EVERY)
        ):
            gateway = self.gateway.transaction_status(
                request_txn_id=payment["request_txn_id"],
                provider_txn_id=payment.get("provider_txn_id")
                or (hint.provider_txn_id if hint else ""),
                now=now,
            )
            self._update(
                payment_id,
                last_checked_at=db._to_naive_utc(now),
                check_count=int(payment.get("check_count") or 0) + 1,
            )
            verdict = gateway.state

        if verdict == "paid" or (hint is not None and hint.succeeded):
            source = gateway if verdict == "paid" else None
            self._mark_paid(
                payment_id,
                provider_txn_id=(source.provider_txn_id if source else "")
                or (hint.provider_txn_id if hint else ""),
                provider_ref=(source.reference if source else "")
                or (hint.reference if hint else ""),
                code=(source.code if source else "") or (hint.code if hint else ""),
                message="Confirmed by InTouchPay" if source else (hint.message if hint else ""),
                allow_from=("pending", "expired", "failed"),
            )
            self.fulfil(payment_id)
            return "paid"

        final_failure = verdict == "failed" or (
            hint is not None
            and not hint.still_pending
            and intouch.classify(hint.code, hint.status) == "failed"
        )
        if final_failure and status == "pending":
            code = (gateway.code if gateway and verdict == "failed" else "") or (
                hint.code if hint else ""
            )
            message = (gateway.message if gateway and verdict == "failed" else "") or (
                hint.message if hint else ""
            )
            self._update(
                payment_id,
                status="failed",
                provider_code=code[:16] or None,
                provider_message=(
                    message or intouch.RESPONSE_CODES.get(code, "Payment failed")
                )[:255],
            )
            return "failed"
        return status

    def reconcile_all(self, *, days: int = 90, limit: int = 300) -> dict[str, int]:
        """Re-checks unsettled payments with InTouchPay, and finishes any paid
        payment whose licence was never issued.

        Runs at start-up and every minute, so a lost callback, a server restart
        or a payment that "timed out" on the phone still ends up paid and
        licensed once the money really arrived.
        """
        counts = {"checked": 0, "paid": 0, "failed": 0, "fulfilled": 0}
        since = db._to_naive_utc(self.now() - timedelta(days=days))
        recent = db._to_naive_utc(self.now() - timedelta(seconds=20))
        due = db._to_naive_utc(self.now() - CHECK_EVERY)
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id FROM payments WHERE status='paid' AND fulfilled_at IS NULL "
                    "AND created_at >= %s",
                    (since,),
                )
                unfulfilled = [row["id"] for row in cur.fetchall()]
                cur.execute(
                    "SELECT id FROM payments WHERE status IN ('pending','expired','failed') "
                    "AND amount > 0 AND created_at >= %s AND created_at <= %s "
                    "AND (last_checked_at IS NULL OR last_checked_at <= %s) "
                    "ORDER BY created_at DESC LIMIT %s",
                    (since, recent, due, limit),
                )
                unsettled = [row["id"] for row in cur.fetchall()]
        for payment_id in unfulfilled:
            self.fulfil(payment_id)
            counts["fulfilled"] += 1
        if self.mode != "live" or not self.gateway.configured:
            return counts
        for payment_id in unsettled:
            counts["checked"] += 1
            outcome = self.verify(payment_id)
            if outcome in counts:
                counts[outcome] += 1
        return counts

    def claim(self, *, install_id: str, fingerprint: str) -> dict[str, Any] | None:
        """A paid new licence this device bought but has not activated yet.

        Lets the app pick up a licence even if it stopped waiting before the
        payment was confirmed. Only the seat code is returned, and a seat code
        binds to the machine that activates it.
        """
        install_id, fingerprint = (install_id or "").strip(), (fingerprint or "").strip()
        if not install_id or not fingerprint:
            return None
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT p.id, p.licence_id, p.activation_code FROM payments p "
                    "WHERE p.status='paid' AND p.fulfilled_at IS NOT NULL "
                    "AND p.activation_code IS NOT NULL AND p.install_id=%s "
                    "AND p.device_fingerprint=%s "
                    "AND EXISTS (SELECT 1 FROM licence_codes c WHERE c.licence_id = p.licence_id "
                    "  AND c.status='active' AND c.device_id IS NULL) "
                    "ORDER BY p.paid_at DESC LIMIT 1",
                    (install_id[:64], fingerprint[:128]),
                )
                row = cur.fetchone()
        if not row:
            return None
        return {
            "paymentId": row["id"],
            "licenceId": row["licence_id"],
            "activationCode": row["activation_code"],
        }

    # --------------------------------------------------------------- status
    def status(
        self,
        payment_id: str,
        poll_token: str,
        *,
        install_id: str = "",
        device_fingerprint: str = "",
    ) -> dict[str, Any]:
        payment = self._authorised(payment_id, poll_token)
        if payment["status"] in ("pending", "expired", "failed"):
            # The app is waiting: ask InTouchPay rather than rely on a callback.
            self.verify(payment_id)
            payment = self._load(payment_id)
        if payment["status"] == "pending":
            age = self.now() - db._aware(payment["created_at"])
            if age > timedelta(seconds=settings.payment_pending_ttl_seconds):
                self._update(payment_id, status="expired")
                payment["status"] = "expired"
        if payment["status"] == "paid":
            self.fulfil(payment_id)
            payment = self._load(payment_id)
            if payment and not payment.get("activation_code"):
                self._ensure_renewal_code(
                    payment,
                    install_id=install_id,
                    device_fingerprint=device_fingerprint,
                )
                payment = self._load(payment_id)
        return self._public(payment, include_code=True)

    def _ensure_renewal_code(
        self,
        payment: dict[str, Any],
        *,
        install_id: str = "",
        device_fingerprint: str = "",
    ) -> None:
        """Repairs a renewal paid before this install had a fresh code.

        Older coding issued no code when the server already knew the machine,
        even after the app was reinstalled. On the next status poll, give such
        a computer a new code for its own seat. A still-signed-in computer gets
        nothing, so its working session is left alone.
        """
        if (
            payment["kind"] != "renewal"
            or not payment.get("licence_id")
            or not payment.get("fulfilled_at")
        ):
            return
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT * FROM payments WHERE id=%s FOR UPDATE",
                    (payment["id"],),
                )
                current = cur.fetchone()
            if current is None or current.get("activation_code"):
                return
            licence = self.licences.store.get_licence(conn, current["licence_id"])
            if licence is None or licence["status"] == "revoked":
                return
            code = self.licences.code_for_device(
                conn,
                current["licence_id"],
                device_fingerprint or current.get("device_fingerprint") or "",
                actor=f"payment:{current['id'][:8]}",
                install_id=install_id or current.get("install_id") or "",
                had_session=current.get("had_session"),
            )
            if not code:
                return
            naive = db._to_naive_utc(self.now())
            with conn.cursor() as cur:
                cur.execute(
                    "UPDATE payments SET activation_code=%s, updated_at=%s "
                    "WHERE id=%s",
                    (code, naive, current["id"]),
                )

    def _public(self, payment: dict[str, Any], *, include_code: bool) -> dict[str, Any]:
        status = payment["status"]
        messages = {
            "pending": "Waiting for the payment to be approved on the phone.",
            "paid": "Payment received.",
            "failed": payment.get("provider_message") or "The payment did not go through.",
            "expired": "No answer from the phone. Start the payment again.",
            "cancelled": "The payment was cancelled.",
        }
        data: dict[str, Any] = {
            "paymentId": payment["id"],
            "status": status,
            "kind": payment["kind"],
            "amount": int(payment["amount"]),
            "currency": payment["currency"],
            "months": int(payment["months"]),
            "licenceId": payment.get("licence_id"),
            "message": messages.get(status, ""),
            "fulfilled": payment.get("fulfilled_at") is not None,
        }
        if (
            include_code
            and status == "paid"
            and payment.get("activation_code")
        ):
            data["activationCode"] = payment["activation_code"]
        if payment.get("licence_id") and payment.get("fulfilled_at"):
            with db.connection() as conn:
                licence = self.licences.store.get_licence(conn, payment["licence_id"])
            if licence:
                data["expiresAt"] = iso(db._aware(licence["expires_at"]))
        return data

    # ------------------------------------------------------------ fulfilment
    def fulfil(self, payment_id: str) -> None:
        """Issues or extends the licence for a paid payment, exactly once."""
        mail: dict[str, Any] | None = None
        renewal = False
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM payments WHERE id=%s FOR UPDATE", (payment_id,))
                payment = cur.fetchone()
            if payment is None or payment["status"] != "paid" or payment["fulfilled_at"]:
                return
            months = int(payment["months"])
            now = self.now()
            actor = f"payment:{payment_id[:8]}"
            renewal = payment["kind"] == "renewal" and bool(payment.get("licence_id"))

            if renewal:
                licence = self.licences.store.get_licence(conn, payment["licence_id"])
                current = db._aware(licence["expires_at"]) if licence else None
                # Paying early adds to the current term; paying late starts now.
                base = current if current and current > now else now
                new_expiry = add_months(base, months)
                # Also clears a suspension, e.g. one for non-payment.
                self.licences.store.extend_licence(conn, payment["licence_id"], new_expiry)
                # A renewal that named a plan switches to it, so the school gets
                # the price and seats it just paid for.
                purchased_plan = self.plans.get(payment.get("plan_code"), conn=conn)
                if purchased_plan is not None:
                    self.licences.store.set_licence_plan(
                        conn, payment["licence_id"], purchased_plan.code
                    )
                    seats = int(payment.get("seats") or purchased_plan.seats or 1)
                    self.licences.store.set_licence_seats(
                        conn, payment["licence_id"], max(1, seats)
                    )
                # A computer that paid without holding a seat (reinstalled, or
                # never activated) gets a free seat's code to activate with.
                seat_code = self.licences.code_for_device(
                    conn,
                    payment["licence_id"],
                    payment.get("device_fingerprint") or "",
                    actor=actor,
                    install_id=payment.get("install_id") or "",
                    had_session=payment.get("had_session"),
                )
                self.licences.store.add_event(
                    conn,
                    event="licence_extended",
                    licence_id=payment["licence_id"],
                    actor=actor,
                    detail=f"paid {payment['amount']} RWF, until {iso(new_expiry)}",
                )
                naive = db._to_naive_utc(now)
                with conn.cursor() as cur:
                    cur.execute(
                        "UPDATE payments SET fulfilled_at=%s, updated_at=%s, "
                        "activation_code=COALESCE(%s, activation_code) WHERE id=%s",
                        (naive, naive, seat_code, payment_id),
                    )
                # A renewal only needs an email when this computer received a
                # new code to activate; a device already holding a seat gets
                # none, and the app shows the extended expiry by itself.
                if seat_code:
                    paid_plan = purchased_plan or self.plans.get(
                        (licence or {}).get("plan_code")
                    )
                    mail = {
                        "payment": payment,
                        "codes": [seat_code],
                        "plan": paid_plan.name if paid_plan else "",
                        "expires_at": new_expiry,
                    }

        if renewal:
            self._activate_in_pocketbase(payment, extend=True)
            if mail:
                self._send_licence_codes(mail)
            return

        # A new licence. LicenceService.issue runs its own transaction, so a
        # second fulfil racing this one is caught below and its licence revoked.
        plan = self.plans.get(payment.get("plan_code")) or self.plans.default()
        seats = int(payment.get("seats") or plan.seats or 1)
        issued = self.licences.issue(
            school_code=payment["school_code"],
            school_name=payment["school_name"],
            plan=plan.tier,
            seats=max(1, seats),
            issued_to=payment["phone"],
            notes=(
                f"Paid online: {payment['amount']} RWF for {months} month(s), "
                f"payment {payment_id}"
            ),
            valid_until=add_months(now, months),
            actor=actor,
        )
        code = issued["codes"][0]["code"]
        licence_id = issued["licence"]["licenceId"]
        with db.transaction() as conn:
            self.licences.store.set_licence_plan(conn, licence_id, plan.code)
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT fulfilled_at FROM payments WHERE id=%s FOR UPDATE",
                    (payment_id,),
                )
                row = cur.fetchone()
                if row and row["fulfilled_at"]:
                    duplicate = True
                else:
                    duplicate = False
                    naive = db._to_naive_utc(self.now())
                    cur.execute(
                        "UPDATE payments SET licence_id=%s, activation_code=%s, "
                        "fulfilled_at=%s, updated_at=%s WHERE id=%s",
                        (licence_id, code, naive, naive, payment_id),
                    )
        if duplicate:
            self.licences.revoke_licence(
                licence_id, reason="duplicate fulfilment", actor=actor
            )
        else:
            self._activate_in_pocketbase(payment, extend=False)
            self._send_licence_codes(
                {
                    "payment": payment,
                    "codes": [item["code"] for item in issued["codes"]],
                    "plan": plan.name,
                    "expires_at": add_months(now, months),
                }
            )

    def _activate_in_pocketbase(
        self, payment: dict[str, Any], *, extend: bool
    ) -> None:
        """Switches the PocketBase school on after a confirmed payment.

        The older signed-code path stays valid, so a PB outage must not fail
        the payment. The admin panel can still turn the school on by hand.
        """
        if not pocketbase.enabled():
            log.warning(
                "Payment %s paid, but PocketBase activation is not configured",
                payment["id"],
            )
            return
        plan = self.plans.get(payment.get("plan_code")) or self.plans.default()
        seats = max(1, int(payment.get("seats") or plan.seats or 1))
        try:
            ActivationService(pocketbase.client()).activate_paid(
                payment["school_code"],
                seats=seats,
                plan=plan.code,
                extend=extend,
            )
        except Exception:  # noqa: BLE001 - the payment is already fulfilled
            log.exception(
                "Payment %s could not activate %s in PocketBase; use the admin panel",
                payment["id"],
                payment["school_code"],
            )

    def _send_licence_codes(self, mail: dict[str, Any]) -> None:
        """Emails the school its activation code(s) after a successful payment.

        Delivery is best-effort: the payment is already fulfilled, so a mail
        problem must only be logged, never raised back into the gateway.
        """
        payment = mail["payment"]
        address = (payment.get("contact_email") or "").strip()
        if not address:
            return
        if uses_automatic_activation(payment.get("app_version")):
            self._send_licence_receipt(mail)
            return
        expires = mail.get("expires_at")
        try:
            email_sender.send_licence_email(
                email=address,
                school_name=payment["school_name"],
                codes=mail["codes"],
                plan=mail["plan"],
                expires_on=(
                    expires.strftime("%d %B %Y").lstrip("0")
                    if isinstance(expires, datetime)
                    else str(expires or "")
                ),
            )
        except Exception:  # noqa: BLE001 - never break a paid fulfilment
            log.exception("Could not email licence codes for %s", payment["id"])

    def _send_licence_receipt(self, mail: dict[str, Any]) -> None:
        """Confirms a 1.7+ payment without putting an unused code in the inbox."""
        payment = mail["payment"]
        address = (payment.get("contact_email") or "").strip()
        if not address:
            return
        expires = mail.get("expires_at")
        try:
            email_sender.send_licence_receipt(
                email=address,
                school_name=payment["school_name"],
                plan=mail.get("plan", ""),
                expires_on=(
                    expires.strftime("%d %B %Y").lstrip("0")
                    if isinstance(expires, datetime)
                    else str(expires or "")
                ),
                renewed=payment.get("kind") == "renewal",
            )
        except Exception:  # noqa: BLE001 - never break a paid fulfilment
            log.exception("Could not email licence receipt for %s", payment["id"])

    # --------------------------------------------------------------- mock
    def mock_approve(self, payment_id: str, *, succeed: bool = True) -> dict[str, Any]:
        if self.mode != "mock":
            raise PaymentError("Not available.", 404)
        payment = self._load(payment_id)
        if payment is None:
            raise PaymentError("Unknown payment.", 404)
        if payment["status"] == "pending":
            if succeed:
                self._mark_paid(payment_id, provider_ref="mock", message="Mock payment")
            else:
                self._update(payment_id, status="failed", provider_message="Mock refusal")
        self.fulfil(payment_id)
        return self._public(self._load(payment_id), include_code=False)

    # --------------------------------------------------------------- admin
    def list_payments(self, *, limit: int = 200) -> list[dict[str, Any]]:
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id, request_txn_id, kind, status, school_code, school_name, "
                    "phone, months, subtotal, coupon_code, discount_percent, discount, "
                    "amount, currency, licence_id, provider_txn_id, provider_ref, "
                    "provider_code, provider_message, created_at, paid_at, fulfilled_at "
                    "FROM payments ORDER BY created_at DESC LIMIT %s",
                    (max(1, min(int(limit), 1000)),),
                )
                rows = cur.fetchall()
        return [self._admin_payment(row) for row in rows]

    def admin_mark_paid(self, payment_id: str, *, reference: str, actor: str) -> dict[str, Any]:
        """For a payment the gateway confirmed but whose callback never came."""
        payment = self._load(payment_id)
        if payment is None:
            raise PaymentError("Unknown payment.", 404)
        if payment["status"] not in ("pending", "expired", "failed"):
            raise PaymentError(f"This payment is already {payment['status']}.", 409)
        self._mark_paid(
            payment_id,
            provider_ref=(reference or "")[:64],
            message=f"Confirmed by {actor}",
            allow_from=("pending", "expired", "failed"),
        )
        self.fulfil(payment_id)
        return self._admin_payment(self._load(payment_id))

    def _admin_payment(self, row: dict[str, Any]) -> dict[str, Any]:
        out = dict(row)
        for key in ("created_at", "paid_at", "fulfilled_at"):
            value = db._aware(out.get(key))
            out[key] = iso(value) if value else None
        if isinstance(out.get("discount_percent"), Decimal):
            out["discount_percent"] = float(out["discount_percent"])
        out.pop("activation_code", None)
        out.pop("callback_hash", None)
        out.pop("poll_hash", None)
        return out

    def list_coupons(self) -> list[dict[str, Any]]:
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM coupons ORDER BY created_at DESC")
                rows = cur.fetchall()
        return [self._coupon_json(row) for row in rows]

    def create_coupon(
        self,
        *,
        code: str,
        percent_off: float,
        max_uses: int | None = None,
        valid_from: datetime | None = None,
        valid_until: datetime | None = None,
        notes: str = "",
        actor: str = "admin",
    ) -> dict[str, Any]:
        code = normalize_coupon(code)
        if not code or len(code) > 64 or not code.replace("-", "").replace("_", "").isalnum():
            raise PaymentError("Use letters, numbers, - or _ for the coupon code.")
        percent = Decimal(str(percent_off))
        if percent <= 0 or percent > 100:
            raise PaymentError("The discount must be more than 0% and at most 100%.")
        if max_uses is not None and int(max_uses) < 1:
            raise PaymentError("Leave the use limit empty, or set it to 1 or more.")
        if valid_from and valid_until and valid_until <= valid_from:
            raise PaymentError("The end date must be after the start date.")
        now = db._to_naive_utc(self.now())
        coupon_id = new_id()
        with db.transaction() as conn:
            if self._find_coupon(conn, code):
                raise PaymentError("A coupon with that code already exists.", 409)
            with conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO coupons (id, code, percent_off, max_uses, used_count, "
                    "valid_from, valid_until, active, notes, created_by, created_at, "
                    "updated_at) VALUES (%s,%s,%s,%s,0,%s,%s,1,%s,%s,%s,%s)",
                    (
                        coupon_id,
                        code,
                        percent,
                        int(max_uses) if max_uses is not None else None,
                        db._to_naive_utc(valid_from) if valid_from else None,
                        db._to_naive_utc(valid_until) if valid_until else None,
                        (notes or "")[:255],
                        (actor or "admin")[:191],
                        now,
                        now,
                    ),
                )
            return self._coupon_json(self._find_coupon(conn, code))

    def set_coupon_active(self, coupon_id: str, active: bool) -> dict[str, Any]:
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "UPDATE coupons SET active=%s, updated_at=%s WHERE id=%s",
                    (1 if active else 0, db._to_naive_utc(self.now()), coupon_id),
                )
                if cur.rowcount == 0:
                    cur.execute("SELECT id FROM coupons WHERE id=%s", (coupon_id,))
                    if cur.fetchone() is None:
                        raise PaymentError("Unknown coupon.", 404)
                cur.execute("SELECT * FROM coupons WHERE id=%s", (coupon_id,))
                return self._coupon_json(cur.fetchone())

    def _coupon_json(self, row: dict[str, Any] | None) -> dict[str, Any]:
        if row is None:
            return {}
        out: dict[str, Any] = {
            "id": row["id"],
            "code": row["code"],
            "percentOff": float(row["percent_off"]),
            "maxUses": row.get("max_uses"),
            "usedCount": int(row.get("used_count") or 0),
            "active": bool(row.get("active")),
            "notes": row.get("notes") or "",
            "createdBy": row.get("created_by") or "",
        }
        for key, name in (
            ("valid_from", "validFrom"),
            ("valid_until", "validUntil"),
            ("created_at", "createdAt"),
        ):
            value = db._aware(row.get(key))
            out[name] = iso(value) if value else None
        return out

    # -------------------------------------------------------------- helpers
    def _mark_paid(
        self,
        payment_id: str,
        *,
        provider_txn_id: str = "",
        provider_ref: str = "",
        code: str = "",
        message: str = "",
        allow_from: tuple[str, ...] = ("pending",),
    ) -> None:
        now = db._to_naive_utc(self.now())
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM payments WHERE id=%s FOR UPDATE", (payment_id,))
                payment = cur.fetchone()
                if payment is None or payment["status"] not in allow_from:
                    return
                cur.execute(
                    "UPDATE payments SET status='paid', paid_at=%s, updated_at=%s, "
                    "provider_txn_id=COALESCE(NULLIF(%s,''), provider_txn_id), "
                    "provider_ref=COALESCE(NULLIF(%s,''), provider_ref), "
                    "provider_code=COALESCE(NULLIF(%s,''), provider_code), "
                    "provider_message=%s WHERE id=%s",
                    (
                        now,
                        now,
                        provider_txn_id[:64],
                        provider_ref[:64],
                        code[:16],
                        (message or "Paid")[:255],
                        payment_id,
                    ),
                )
                if payment.get("coupon_id"):
                    cur.execute(
                        "UPDATE coupons SET used_count = used_count + 1, updated_at=%s "
                        "WHERE id=%s",
                        (now, payment["coupon_id"]),
                    )

    def _update(self, payment_id: str, **fields: Any) -> None:
        if not fields:
            return
        fields["updated_at"] = db._to_naive_utc(self.now())
        columns = ", ".join(f"{name}=%s" for name in fields)
        with db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    f"UPDATE payments SET {columns} WHERE id=%s",
                    (*fields.values(), payment_id),
                )

    def _load(self, payment_id: str) -> dict[str, Any] | None:
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM payments WHERE id=%s", (payment_id,))
                return cur.fetchone()

    def _payment_by_request(self, conn: Any, request_id: str, *, for_update: bool = False):
        lock = " FOR UPDATE" if for_update else ""
        request_id = (request_id or "").strip()
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM payments WHERE request_txn_id=%s" + lock, (request_id,)
            )
            row = cur.fetchone()
            if row is None and request_id.isdigit():
                # The gateway may echo the id as a number, losing leading zeros.
                cur.execute(
                    "SELECT * FROM payments WHERE TRIM(LEADING '0' FROM request_txn_id)=%s"
                    + lock,
                    (request_id.lstrip("0"),),
                )
                row = cur.fetchone()
            return row

    def _authorised(self, payment_id: str, poll_token: str) -> dict[str, Any]:
        payment = self._load(payment_id)
        if payment is None or not hmac.compare_digest(
            payment["poll_hash"], _hash(poll_token or "")
        ):
            raise PaymentError("Unknown payment.", 404)
        return payment
