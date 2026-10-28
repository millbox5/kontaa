from __future__ import annotations

import hashlib
import json
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from urllib.parse import parse_qs

import httpx
import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from app import db
from app.licensing.service import LicenceService
from app.licensing.tokens import TokenSigner
from app.payments import intouch
from app.payments.intouch import InTouchPayClient
from app.payments.pricing import PricingError, coupon_problem, quote
from app.payments.service import (
    PaymentError,
    PaymentService,
    add_months,
    uses_automatic_activation,
)
from app.services import email_sender
from app.settings import settings

# ---------------------------------------------------------------- gateway


def test_password_follows_the_documented_formula():
    stamp = "20161231115242"
    expected = hashlib.sha256(b"bob" + b"ACC1" + b"secret" + stamp.encode()).hexdigest()
    assert intouch.request_password("bob", "ACC1", "secret", stamp) == expected


def test_timestamp_is_utc_yyyymmddhhmmss():
    when = datetime(2026, 10, 26, 9, 5, 7, tzinfo=timezone(timedelta(hours=2)))
    assert intouch.timestamp(when) == "20261026070507"


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("0781234567", "250781234567"),
        ("+250 788 123 456", "250788123456"),
        ("250731234567", "250731234567"),
        ("721234567", "250721234567"),
    ],
)
def test_phone_numbers_are_normalised(raw, expected):
    assert intouch.normalize_phone(raw) == expected


@pytest.mark.parametrize("raw", ["", "0751234567", "078123", "250612345678", "abc"])
def test_bad_phone_numbers_are_refused(raw):
    with pytest.raises(ValueError):
        intouch.normalize_phone(raw)


def test_callback_parses_the_documented_and_flat_shapes():
    documented = intouch.parse_callback(
        {
            "jsonpayload": {
                "requesttransactionid": "4522233",
                "transactionid": "6004994884",
                "responsecode": "01",
                "status": "Successfull",
                "statusdesc": "Successfully Processed Transaction",
                "referenceno": "312333883",
            }
        }
    )
    assert documented.succeeded
    assert documented.request_txn_id == "4522233"
    assert documented.reference == "312333883"

    flat = intouch.parse_callback({"requesttransactionid": "9", "responsecode": "1005"})
    assert not flat.succeeded and not flat.still_pending

    with pytest.raises(ValueError):
        intouch.parse_callback({"jsonpayload": {}})


def test_request_payment_posts_the_documented_form():
    seen: dict = {}

    def handler(request: httpx.Request) -> httpx.Response:
        seen["url"] = str(request.url)
        seen["form"] = {k: v[0] for k, v in parse_qs(request.content.decode()).items()}
        return httpx.Response(
            200,
            json={
                "status": "Pending",
                "requesttransactionid": "123",
                "success": True,
                "responsecode": "1000",
                "transactionid": 1425,
                "message": "Transaction Pending",
            },
        )

    client = InTouchPayClient(
        base_url="https://gateway.test/api",
        username="bob",
        account_no="ACC1",
        partner_password="secret",
        transport=httpx.MockTransport(handler),
    )
    now = datetime(2026, 10, 26, 7, 0, 0, tzinfo=timezone.utc)
    result = client.request_payment(
        amount=60000,
        phone="250781234567",
        request_txn_id="123",
        callback_url="https://api.test/cb/tok",
        now=now,
    )
    assert result.accepted and result.code == "1000"
    assert result.provider_txn_id == "1425"
    assert seen["url"] == "https://gateway.test/api/requestpayment/"
    form = seen["form"]
    assert form["username"] == "bob"
    assert form["accountno"] == "ACC1"
    assert form["amount"] == "60000"
    assert form["timestamp"] == "20261026070000"
    assert form["password"] == intouch.request_password("bob", "ACC1", "secret", "20261026070000")
    assert form["mobilephone"] == form["mobilephoneno"] == "250781234567"
    assert form["callbackurl"] == "https://api.test/cb/tok"
    assert "secret" not in form.values()


def test_request_payment_explains_payer_errors():
    client = InTouchPayClient(
        base_url="https://gateway.test/api",
        username="u",
        account_no="a",
        partner_password="p",
        transport=httpx.MockTransport(
            lambda r: httpx.Response(200, json={"success": False, "responsecode": "1002"})
        ),
    )
    result = client.request_payment(
        amount=1, phone="250781234567", request_txn_id="1", callback_url="x"
    )
    assert not result.accepted
    assert "not registered" in result.message


# ---------------------------------------------------------------- pricing


def test_default_price_is_sixty_thousand_a_month(monkeypatch):
    monkeypatch.setattr(settings, "plan_monthly_price_rwf", 60000)
    assert quote(1).amount == 60000
    assert quote(3).amount == 180000


def test_coupon_takes_a_percentage_off(monkeypatch):
    monkeypatch.setattr(settings, "plan_monthly_price_rwf", 60000)
    priced = quote(3, {"id": "c", "code": "TERM20", "percent_off": Decimal("20")})
    assert priced.subtotal == 180000
    assert priced.discount == 36000
    assert priced.amount == 144000
    assert priced.coupon_code == "TERM20"
    assert quote(1, {"percent_off": 100}).amount == 0
    # Whole francs, rounded half up.
    assert quote(1, {"percent_off": Decimal("12.5")}).discount == 7500


def test_months_must_be_in_range(monkeypatch):
    monkeypatch.setattr(settings, "plan_max_months", 12)
    for bad in (0, 13, "x"):
        with pytest.raises(PricingError):
            quote(bad)


def test_coupon_problems():
    now = datetime(2026, 10, 26, tzinfo=timezone.utc)
    good = {"active": 1, "used_count": 0, "max_uses": 5}
    assert coupon_problem(good, now) is None
    assert "exist" in coupon_problem(None, now)
    assert "active" in coupon_problem({**good, "active": 0}, now)
    assert "used up" in coupon_problem({**good, "used_count": 5}, now)
    assert "expired" in coupon_problem({**good, "valid_until": now - timedelta(days=1)}, now)
    assert "yet" in coupon_problem({**good, "valid_from": now + timedelta(days=1)}, now)


def test_add_months_clamps_to_month_end():
    assert add_months(datetime(2026, 1, 31), 1) == datetime(2026, 2, 28)
    assert add_months(datetime(2026, 11, 15), 3) == datetime(2027, 2, 15)


# ------------------------------------------------------------ integration


def _mysql_available() -> bool:
    try:
        return db.ping()
    except Exception:
        return False


SCHOOL = "__PYTEST_PAY__"


@pytest.fixture
def services():
    db.ensure_schema()
    licences = LicenceService(signer=TokenSigner(Ed25519PrivateKey.generate()))
    payments = PaymentService(licences=licences, mode="mock")
    yield licences, payments
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT licence_id FROM licences WHERE school_code=%s", (SCHOOL,))
            ids = [row["licence_id"] for row in cur.fetchall()]
            for table in (
                "licence_sessions",
                "licence_devices",
                "licence_codes",
                "licence_events",
                "licence_token_jti",
            ):
                for licence_id in ids:
                    cur.execute(f"DELETE FROM {table} WHERE licence_id=%s", (licence_id,))
            cur.execute("DELETE FROM licences WHERE school_code=%s", (SCHOOL,))
            cur.execute("DELETE FROM payments WHERE school_code=%s", (SCHOOL,))
            cur.execute("DELETE FROM coupons WHERE code LIKE 'PYTEST%%'")


def _checkout(payments: PaymentService, **extra):
    args = dict(
        school_code=SCHOOL,
        school_name="Pytest School",
        phone="0781234567",
        months=1,
        install_id="install-1",
        device_fingerprint="fp-1",
        machine_id="fp-1",
        device_name="PC",
        app_version="test",
    )
    args.update(extra)
    return payments.checkout(**args)


def _callback_token(payment_id: str) -> str:
    """Tests cannot read the hashed token back, so plant a known one."""
    token = "pytest-callback-token"
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE payments SET callback_hash=%s WHERE id=%s",
                (hashlib.sha256(token.encode()).hexdigest(), payment_id),
            )
            cur.execute("SELECT request_txn_id FROM payments WHERE id=%s", (payment_id,))
            return token, cur.fetchone()["request_txn_id"]


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_paid_callback_issues_a_licence_the_app_can_activate(services):
    licences, payments = services
    payments.create_coupon(code="pytest25", percent_off=25, max_uses=2, actor="pytest")

    started = _checkout(payments, coupon_code="PYTEST25")
    assert started["status"] == "pending"
    assert started["amount"] == 45000
    assert started["quote"]["discountPercent"] == 25
    assert "activationCode" not in started

    token, request_id = _callback_token(started["paymentId"])
    body = {"jsonpayload": {"requesttransactionid": request_id, "responsecode": "01",
                            "status": "Successfull", "transactionid": "T1",
                            "referenceno": "R1"}}

    # A callback without the payment's secret is acknowledged but trusted for
    # nothing: with no gateway to ask (mock mode) the payment stays pending.
    assert payments.handle_callback("wrong-token", body)["success"] is True
    assert payments.status(started["paymentId"], started["pollToken"])["status"] == "pending"

    reply = payments.handle_callback(token, body)
    assert reply == {"message": "success", "success": True, "request_id": request_id}
    # A repeated callback is harmless.
    payments.handle_callback(token, body)

    done = payments.status(started["paymentId"], started["pollToken"])
    assert done["status"] == "paid" and done["fulfilled"]
    code = done["activationCode"]

    session = licences.activate(
        code=code, fingerprint="fp-1", machine_id="fp-1", install_id="install-1",
        app_version="test", ip="127.0.0.1",
    )
    assert session["accepted"] is True

    coupon = [c for c in payments.list_coupons() if c["code"] == "PYTEST25"][0]
    assert coupon["usedCount"] == 1

    with pytest.raises(PaymentError):
        payments.status(started["paymentId"], "not-the-poll-token")


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_the_activation_code_is_emailed_after_a_paid_checkout(services, monkeypatch):
    _, payments = services
    sent: list[dict] = []
    monkeypatch.setattr(
        email_sender,
        "send_licence_email",
        lambda **kwargs: sent.append(kwargs) or "email",
    )

    started = _checkout(payments, email=" Bursar@Example.com ")
    payments.mock_approve(started["paymentId"])
    state = payments.status(started["paymentId"], started["pollToken"])

    assert len(sent) == 1
    assert sent[0]["email"] == "bursar@example.com"
    assert sent[0]["school_name"] == "Pytest School"
    assert sent[0]["codes"] == [state["activationCode"]]
    assert sent[0]["plan"]
    assert sent[0]["expires_on"]


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_renewal_extends_the_current_licence(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    code = payments.status(first["paymentId"], first["pollToken"])["activationCode"]
    session = licences.activate(
        code=code, fingerprint="fp-1", machine_id="fp-1", install_id="install-1",
        app_version="test", ip="127.0.0.1",
    )
    licence_id = session["licence"]["licenceId"]
    with db.connection() as conn:
        before = db._aware(licences.store.get_licence(conn, licence_id)["expires_at"])

    renewal = _checkout(payments, months=2, refresh_token=session["refreshToken"])
    assert renewal["kind"] == "renewal"
    payments.mock_approve(renewal["paymentId"])
    state = payments.status(renewal["paymentId"], renewal["pollToken"])
    assert state["status"] == "paid" and "activationCode" not in state

    with db.connection() as conn:
        after = db._aware(licences.store.get_licence(conn, licence_id)["expires_at"])
    assert after == add_months(before, 2)


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_a_reinstall_on_the_same_machine_gets_a_fresh_code(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    code = payments.status(first["paymentId"], first["pollToken"])["activationCode"]
    session = licences.activate(
        code=code,
        fingerprint="fp-1",
        machine_id="fp-1",
        install_id="install-1",
        app_version="test",
        ip="127.0.0.1",
    )
    licence_id = session["licence"]["licenceId"]

    # The app was uninstalled and reinstalled: same hardware and school, but a
    # new install id and no local licence. The server still has the old binding.
    again = _checkout(payments, install_id="install-2")
    assert again["kind"] == "renewal"
    payments.mock_approve(again["paymentId"])
    state = payments.status(again["paymentId"], again["pollToken"])
    assert state["licenceId"] == licence_id
    assert state["activationCode"]

    reinstalled = licences.activate(
        code=state["activationCode"],
        fingerprint="fp-1",
        machine_id="fp-1",
        install_id="install-2",
        app_version="test",
        ip="127.0.0.1",
    )
    assert reinstalled["accepted"] is True
    assert reinstalled["licence"]["licenceId"] == licence_id


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_paying_after_removing_the_licence_gets_a_code(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    code = payments.status(first["paymentId"], first["pollToken"])["activationCode"]
    session = licences.activate(
        code=code, fingerprint="fp-1", machine_id="fp-1", install_id="install-1",
        app_version="test", ip="127.0.0.1",
    )

    # "Remove this licence" clears the app's token but leaves the server
    # device bound. Paying again must hand this same computer a new code.
    again = _checkout(payments)
    assert again["kind"] == "renewal"
    payments.mock_approve(again["paymentId"])
    state = payments.status(again["paymentId"], again["pollToken"])
    assert state["licenceId"] == session["licence"]["licenceId"]
    assert state["activationCode"]

    reactivated = licences.activate(
        code=state["activationCode"],
        fingerprint="fp-1",
        machine_id="fp-1",
        install_id="install-1",
        app_version="test",
        ip="127.0.0.1",
    )
    assert reactivated["accepted"] is True


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_a_revoked_seat_is_reused_by_the_next_paying_computer(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    code = payments.status(first["paymentId"], first["pollToken"])["activationCode"]
    session = licences.activate(
        code=code, fingerprint="fp-1", machine_id="fp-1", install_id="install-1",
        app_version="test", ip="127.0.0.1",
    )
    licence_id = session["licence"]["licenceId"]
    with db.connection() as conn:
        device = licences.store.find_device_by_fingerprint(conn, licence_id, "fp-1")
    licences.revoke_device(
        licence_id, device["id"], reason="test", actor="test"
    )

    # A different computer pays: the freed seat becomes its seat.
    again = _checkout(
        payments,
        install_id="install-2",
        device_fingerprint="fp-2",
        machine_id="fp-2",
    )
    assert again["kind"] == "renewal"
    payments.mock_approve(again["paymentId"])
    state = payments.status(again["paymentId"], again["pollToken"])
    assert state["licenceId"] == licence_id
    assert state["activationCode"]

    activated = licences.activate(
        code=state["activationCode"],
        fingerprint="fp-2",
        machine_id="fp-2",
        install_id="install-2",
        app_version="test",
        ip="127.0.0.1",
    )
    assert activated["accepted"] is True


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_status_repairs_a_renewal_from_an_older_install(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    code = payments.status(first["paymentId"], first["pollToken"])["activationCode"]
    session = licences.activate(
        code=code, fingerprint="fp-1", machine_id="fp-1", install_id="install-1",
        app_version="test", ip="127.0.0.1",
    )
    renewal = _checkout(payments, months=2, refresh_token=session["refreshToken"])
    payments.mock_approve(renewal["paymentId"])
    assert payments.status(renewal["paymentId"], renewal["pollToken"])["status"] == "paid"

    # An old payment did not record whether this install held a session, so the
    # status poll now says which install is asking.
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE payments SET had_session=NULL WHERE id=%s",
                (renewal["paymentId"],),
            )
    state = payments.status(
        renewal["paymentId"],
        renewal["pollToken"],
        install_id="install-2",
        device_fingerprint="fp-1",
    )
    assert state["activationCode"]

    reinstalled = licences.activate(
        code=state["activationCode"],
        fingerprint="fp-1",
        machine_id="fp-1",
        install_id="install-2",
        app_version="test",
        ip="127.0.0.1",
    )
    assert reinstalled["accepted"] is True


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_full_discount_needs_no_phone_prompt(services):
    _, payments = services
    payments.create_coupon(code="PYTEST-FREE", percent_off=100, actor="pytest")
    started = _checkout(payments, coupon_code="pytest-free")
    assert started["amount"] == 0
    assert started["status"] == "paid"
    assert started["activationCode"]


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_failed_payment_and_bad_coupon(services):
    _, payments = services
    with pytest.raises(PaymentError):
        _checkout(payments, coupon_code="PYTEST-NOPE")
    with pytest.raises(PaymentError):
        _checkout(payments, phone="0751234567")

    started = _checkout(payments)
    token, request_id = _callback_token(started["paymentId"])
    payments.handle_callback(
        token, {"jsonpayload": {"requesttransactionid": request_id, "responsecode": "1005"}}
    )
    state = payments.status(started["paymentId"], started["pollToken"])
    assert state["status"] == "failed"
    assert "activationCode" not in state


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_live_mode_sends_the_request_to_the_gateway(services, monkeypatch):
    licences, _ = services
    monkeypatch.setattr(settings, "public_base_url", "https://api.example.rw")
    sent: dict = {}

    def handler(request: httpx.Request) -> httpx.Response:
        sent.update({k: v[0] for k, v in parse_qs(request.content.decode()).items()})
        return httpx.Response(200, json={"success": True, "responsecode": "1000",
                                         "transactionid": 77, "status": "Pending"})

    payments = PaymentService(
        licences=licences,
        mode="live",
        gateway=InTouchPayClient(
            base_url="https://gateway.test/api", username="u", account_no="a",
            partner_password="p", transport=httpx.MockTransport(handler),
        ),
    )
    started = _checkout(payments)
    assert started["status"] == "pending"
    assert sent["amount"] == "60000"
    assert sent["callbackurl"].startswith(
        "https://api.example.rw/api/v1/payments/intouch/callback/"
    )


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_callback_route_accepts_json_and_form_bodies(services, monkeypatch):
    import json as _json

    from fastapi.testclient import TestClient

    from app.api import payments as payments_api
    from app.main import app

    licences, payments = services
    monkeypatch.setattr(payments_api, "_payments", lambda: payments)
    client = TestClient(app)

    unknown = client.post(
        "/api/v1/payments/intouch/callback/nope",
        json={"jsonpayload": {"requesttransactionid": "000", "responsecode": "01"}},
    )
    # Always acknowledged, so the gateway does not retry forever.
    assert unknown.status_code == 200

    started = _checkout(payments)
    token, request_id = _callback_token(started["paymentId"])
    form = {"jsonpayload": _json.dumps({"requesttransactionid": request_id,
                                        "responsecode": "01", "status": "Successfull"})}
    reply = client.post(f"/api/v1/payments/intouch/callback/{token}", data=form)
    assert reply.status_code == 200
    assert reply.json()["success"] is True
    assert payments.status(started["paymentId"], started["pollToken"])["status"] == "paid"


def test_callback_basic_auth_is_enforced_when_configured(monkeypatch):
    import base64

    from app.api.payments import _callback_auth_ok

    monkeypatch.setattr(settings, "intouch_callback_username", "intouch")
    monkeypatch.setattr(settings, "intouch_callback_password", "s3cret")
    good = "Basic " + base64.b64encode(b"intouch:s3cret").decode()
    bad = "Basic " + base64.b64encode(b"intouch:nope").decode()
    assert _callback_auth_ok(good)
    assert not _callback_auth_ok(bad)
    assert not _callback_auth_ok(None)


def test_plan_reports_whether_live_payments_are_ready(monkeypatch):
    from fastapi.testclient import TestClient

    from app.main import app

    client = TestClient(app)
    monkeypatch.setattr(settings, "payments_mode", "mock")
    plan = client.get("/api/v1/payments/plan").json()
    assert plan["ready"] is False

    monkeypatch.setattr(settings, "payments_mode", "live")
    monkeypatch.setattr(settings, "intouch_username", "u")
    monkeypatch.setattr(settings, "intouch_account_no", "a")
    monkeypatch.setattr(settings, "intouch_partner_password", "p")
    monkeypatch.setattr(settings, "public_base_url", "https://api.example.rw")
    assert client.get("/api/v1/payments/plan").json()["ready"] is True

    monkeypatch.setattr(settings, "licence_admin_token", "t")
    monkeypatch.setattr(settings, "public_base_url", "")
    config = client.get(
        "/api/v1/admin/payments/config", headers={"X-Admin-Token": "t"}
    ).json()
    assert config["ready"] is False
    assert config["missing"] == [
        "PUBLIC_BASE_URL (an https address InTouchPay can reach)"
    ]

    # Behind an https proxy the address the request came in on is used.
    behind_proxy = client.get(
        "/api/v1/payments/plan",
        headers={"x-forwarded-proto": "https", "x-forwarded-host": "pay.example.rw"},
    ).json()
    assert behind_proxy["ready"] is True


def test_credentials_alone_switch_payments_live(monkeypatch):
    from app.payments import config

    for name in ("intouch_username", "intouch_account_no", "intouch_partner_password"):
        monkeypatch.setattr(settings, name, "")
    monkeypatch.setattr(settings, "payments_mode", "")
    assert config.effective_mode() == "mock"

    for name in ("intouch_username", "intouch_account_no", "intouch_partner_password"):
        monkeypatch.setattr(settings, name, "x")
    assert config.effective_mode() == "live"

    # An explicit choice always wins.
    monkeypatch.setattr(settings, "payments_mode", "mock")
    assert config.effective_mode() == "mock"
    assert any("mock" in gap for gap in config.missing())


def test_callback_base_comes_from_the_request_when_unset(monkeypatch):
    from types import SimpleNamespace

    from app.payments import config

    monkeypatch.setattr(settings, "public_base_url", "")
    request = SimpleNamespace(
        headers={"x-forwarded-proto": "https", "host": "kontaa.example.rw"},
        url=SimpleNamespace(scheme="http"),
    )
    assert config.public_base(request) == "https://kontaa.example.rw"
    plain = SimpleNamespace(headers={"host": "x"}, url=SimpleNamespace(scheme="http"))
    assert config.public_base(plain) == ""
    monkeypatch.setattr(settings, "public_base_url", "https://set.example.rw/")
    assert config.public_base(plain) == "https://set.example.rw"



class _FakeGateway(InTouchPayClient):
    """Answers status queries from a script instead of InTouchPay."""

    def __init__(self, answers):
        super().__init__(username="u", account_no="a", partner_password="p")
        self.answers = list(answers)
        self.asked = []

    def request_payment(self, **kwargs):
        return intouch.RequestResult(True, "1000", "Pending", "T-1")

    def transaction_status(self, *, request_txn_id, provider_txn_id="", now=None):
        self.asked.append(request_txn_id)
        state = self.answers.pop(0) if self.answers else "pending"
        code = {"paid": "01", "failed": "1005", "pending": "1000"}.get(state, "x")
        return intouch.StatusResult(state, code, state, "T-1", "REF-9")


def _live(services, monkeypatch, answers):
    licences, _ = services
    monkeypatch.setattr(settings, "public_base_url", "https://api.example.rw")
    gateway = _FakeGateway(answers)
    return PaymentService(licences=licences, mode="live", gateway=gateway), gateway


def _age(payment_id: str, seconds: int = 120):
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE payments SET created_at = created_at - INTERVAL %s SECOND, "
                "last_checked_at = NULL WHERE id=%s",
                (seconds, payment_id),
            )


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_lost_callback_is_settled_by_asking_intouchpay(services, monkeypatch):
    payments, gateway = _live(services, monkeypatch, ["pending", "paid"])
    started = _checkout(payments)
    first = payments.status(started["paymentId"], started["pollToken"])
    assert first["status"] == "pending"
    _age(started["paymentId"])
    done = payments.status(started["paymentId"], started["pollToken"])
    assert done["status"] == "paid" and done["fulfilled"]
    assert done["activationCode"]
    assert len(gateway.asked) == 2


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_sweep_settles_old_payments_even_ones_marked_failed(services, monkeypatch):
    payments, gateway = _live(services, monkeypatch, [])
    a = _checkout(payments)
    b = _checkout(payments, phone="0788888888")
    # One "timed out", one was wrongly failed by an odd callback code.
    payments._update(a["paymentId"], status="expired")
    payments._update(b["paymentId"], status="failed", provider_code="9999")
    _age(a["paymentId"])
    _age(b["paymentId"])
    gateway.answers = ["paid", "paid"]
    counts = payments.reconcile_all()
    assert counts["paid"] == 2
    for p in (a, b):
        state = payments.status(p["paymentId"], p["pollToken"])
        assert state["status"] == "paid" and state["activationCode"]


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_untrusted_callback_is_verified_with_the_gateway(services, monkeypatch):
    payments, gateway = _live(services, monkeypatch, ["paid"])
    started = _checkout(payments)
    _, request_id = _callback_token(started["paymentId"])
    payments.handle_callback(
        "not-the-secret",
        {"jsonpayload": json.dumps({"requesttransactionid": request_id, "responsecode": "01"})},
    )
    assert payments.status(started["paymentId"], started["pollToken"])["status"] == "paid"
    assert gateway.asked == [request_id]


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_callback_survives_a_dropped_leading_zero(services, monkeypatch):
    _, payments = services
    started = _checkout(payments)
    token, request_id = _callback_token(started["paymentId"])
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE payments SET request_txn_id=%s WHERE id=%s",
                ("0" + request_id[1:], started["paymentId"]),
            )
    payments.handle_callback(
        token,
        {"jsonpayload": {"requesttransactionid": str(int(request_id[1:])), "responsecode": "01",
                         "status": "Successfull"}},
    )
    assert payments.status(started["paymentId"], started["pollToken"])["status"] == "paid"


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_a_device_can_claim_a_licence_it_stopped_waiting_for(services, monkeypatch):
    payments, _ = _live(services, monkeypatch, [])
    started = _checkout(payments)
    assert payments.claim(install_id="install-1", fingerprint="fp-1") is None
    _age(started["paymentId"])
    payments.gateway.answers = ["paid"]
    payments.reconcile_all()
    found = payments.claim(install_id="install-1", fingerprint="fp-1")
    assert found and found["activationCode"]
    assert payments.claim(install_id="install-1", fingerprint="someone-else") is None


def test_new_request_ids_never_start_with_zero():
    from app.payments.service import _request_txn_id

    assert all(_request_txn_id()[0] != "0" for _ in range(500))


def test_callback_jsonpayload_as_a_string_inside_json():
    parsed = intouch.parse_callback(
        {"jsonpayload": json.dumps({"requesttransactionid": "42", "responsecode": "01"})}
    )
    assert parsed.request_txn_id == "42" and parsed.succeeded



def test_status_query_posts_the_documented_fields_and_falls_back_to_json():
    seen = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request.headers.get("content-type", ""))
        if "form" in seen[-1]:
            return httpx.Response(200, json={"message": "bad request"})
        body = json.loads(request.content)
        assert set(body) == {"username", "timestamp", "requesttransactionid",
                             "transactionid", "password"}
        assert body["password"] == intouch.request_password("u", "a", "p", body["timestamp"])
        return httpx.Response(200, json={"success": True, "responsecode": "01",
                                         "status": "Successfull", "transactionid": "T9"})

    client = InTouchPayClient(base_url="https://gw.test/api", username="u",
                              account_no="a", partner_password="p",
                              transport=httpx.MockTransport(handler))
    result = client.transaction_status(request_txn_id="123")
    assert result.state == "paid" and result.provider_txn_id == "T9"
    assert "form" in seen[0] and "json" in seen[1]


# ------------------------------------------------------------ plans & seats


@pytest.fixture
def plans_table():
    db.ensure_schema()
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM plans")
            saved = list(cur.fetchall())
            cur.execute("DELETE FROM plans")
    yield
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM plans")
            for row in saved:
                cols = ", ".join(row)
                marks = ", ".join(["%s"] * len(row))
                cur.execute(f"INSERT INTO plans ({cols}) VALUES ({marks})", tuple(row.values()))


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_plans_seed_from_settings_and_keep_one_default(plans_table):
    from app.payments.plans import PlanError, PlanStore

    store = PlanStore()
    first = store.default()
    assert first.monthly_price == settings.plan_monthly_price_rwf and first.is_default

    store.save({"code": "pytest-pro", "name": "Pro", "tier": "premium",
                "monthlyPrice": 90000, "seats": 3, "maxMonths": 24, "isDefault": True})
    assert store.default().code == "pytest-pro"
    assert [p.code for p in store.list() if p.is_default] == ["pytest-pro"]

    store.save({"code": "pytest-pro", "name": "Pro", "tier": "premium",
                "monthlyPrice": 90000, "seats": 3, "maxMonths": 24, "active": False})
    assert store.get("pytest-pro").active is False
    # Switching off the default promotes another active plan instead of
    # refusing the edit.
    assert store.default().code == first.code
    assert [p.code for p in store.list() if p.is_default] == [first.code]
    with pytest.raises(PlanError):
        store.save({"code": "BAD CODE", "name": "x", "monthlyPrice": 1, "seats": 1, "maxMonths": 1})
    with pytest.raises(PlanError):
        store.save({"code": "pytest-big", "name": "x", "monthlyPrice": 1, "seats": 0, "maxMonths": 1})


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_a_plan_sets_the_price_and_the_seats_of_a_new_licence(services, plans_table):
    licences, payments = services
    payments.plans.save({"code": "pytest-lab", "name": "Computer lab", "tier": "standard",
                         "monthlyPrice": 100000, "seats": 4, "maxMonths": 6})
    started = _checkout(payments, months=2, plan_code="pytest-lab")
    assert started["amount"] == 200000
    assert started["quote"]["seats"] == 4
    payments.mock_approve(started["paymentId"])
    state = payments.status(started["paymentId"], started["pollToken"])
    with db.connection() as conn:
        licence = licences.store.get_licence(conn, state["licenceId"])
    assert int(licence["seats"]) == 4 and licence["plan_code"] == "pytest-lab"

    with pytest.raises(PaymentError):
        _checkout(payments, months=7, plan_code="pytest-lab", school_code="__PYTEST_PAY_OTHER__")
    with pytest.raises(PaymentError):
        _checkout(payments, plan_code="no-such-plan", school_code="__PYTEST_PAY_OTHER__")


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_a_chosen_plan_prices_a_renewal_and_switches_the_licence(services, plans_table):
    licences, payments = services
    payments.plans.save({"code": "pytest-cheap", "name": "Cheap", "tier": "basic",
                         "monthlyPrice": 100, "seats": 2, "maxMonths": 6})
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])

    renewed = _checkout(payments, plan_code="pytest-cheap")
    assert renewed["kind"] == "renewal"
    assert renewed["amount"] == 100
    assert renewed["quote"]["plan"] == "pytest-cheap"

    payments.mock_approve(renewed["paymentId"])
    state = payments.status(renewed["paymentId"], renewed["pollToken"])
    with db.connection() as conn:
        licence = licences.store.get_licence(conn, state["licenceId"])
    assert licence["plan_code"] == "pytest-cheap"
    assert int(licence["seats"]) == 2
    assert payments.plan_for_school(SCHOOL).code == "pytest-cheap"
    assert payments.plan_for_school("__PYTEST_NO_SCHOOL__").code == payments.plans.default().code


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_paying_again_without_a_session_still_adds_to_the_school_licence(services):
    licences, payments = services
    first = _checkout(payments)
    payments.mock_approve(first["paymentId"])
    licence_id = payments.status(first["paymentId"], first["pollToken"])["licenceId"]
    with db.connection() as conn:
        before = db._aware(licences.store.get_licence(conn, licence_id)["expires_at"])

    # A reinstalled computer: no refresh token, a new fingerprint.
    again = _checkout(payments, months=3, install_id="install-2", device_fingerprint="fp-2",
                      machine_id="fp-2")
    assert again["kind"] == "renewal"
    payments.mock_approve(again["paymentId"])
    state = payments.status(again["paymentId"], again["pollToken"])
    assert state["licenceId"] == licence_id
    with db.connection() as conn:
        after = db._aware(licences.store.get_licence(conn, licence_id)["expires_at"])
    assert after == add_months(before, 3)
    # The new computer gets the licence's free seat to activate with.
    session = licences.activate(code=state["activationCode"], fingerprint="fp-2",
                                machine_id="fp-2", install_id="install-2",
                                app_version="test", ip="127.0.0.1")
    assert session["accepted"] is True


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_extending_by_days_adds_to_the_time_left(services):
    licences, _ = services
    now = datetime.now(timezone.utc)
    issued = licences.issue(school_code=SCHOOL, school_name="Pytest School", plan="standard",
                            seats=1, valid_until=now + timedelta(days=40), actor="pytest")
    licence_id = issued["licence"]["licenceId"]
    extended = licences.extend_licence(licence_id, days=365, actor="pytest")
    expires = datetime.fromisoformat(extended["expiresAt"].replace("Z", "+00:00"))
    assert abs((expires - now) - timedelta(days=405)) < timedelta(minutes=5)


@pytest.mark.skipif(not _mysql_available(), reason="MySQL is not available")
def test_seats_grow_with_new_codes_and_shrink_only_to_what_is_used(services):
    licences, _ = services
    issued = licences.issue(school_code=SCHOOL, school_name="Pytest School", plan="standard",
                            seats=2, actor="pytest")
    licence_id = issued["licence"]["licenceId"]
    licences.activate(code=issued["codes"][0]["code"], fingerprint="fp-a", machine_id="fp-a",
                      install_id="i-a", app_version="test", ip="127.0.0.1")

    grown = licences.set_seats(licence_id, 4, actor="pytest")
    assert grown["licence"]["seats"] == 4 and len(grown["newCodes"]) == 2
    extra = licences.activate(code=grown["newCodes"][0]["code"], fingerprint="fp-b",
                              machine_id="fp-b", install_id="i-b", app_version="test",
                              ip="127.0.0.1")
    assert extra["accepted"] is True

    shrunk = licences.set_seats(licence_id, 2, actor="pytest")
    assert shrunk["licence"]["seats"] == 2
    from app.licensing.errors import LicenceFailure
    with pytest.raises(LicenceFailure):
        licences.set_seats(licence_id, 1, actor="pytest")


@pytest.mark.parametrize(
    "version, expected",
    [
        ("1.6.9", False),
        ("1.7.0", True),
        ("1.7.0+1700", True),
        ("1.7", True),
        ("2.0.0-beta", True),
        ("test", False),
        ("", False),
    ],
)
def test_only_1_7_and_later_activate_without_a_code(version, expected):
    assert uses_automatic_activation(version) is expected


def test_a_1_7_payment_gets_a_receipt_instead_of_codes(monkeypatch):
    calls: list[tuple[str, dict]] = []
    monkeypatch.setattr(
        email_sender,
        "send_licence_receipt",
        lambda **kwargs: calls.append(("receipt", kwargs)),
    )
    monkeypatch.setattr(
        email_sender,
        "send_licence_email",
        lambda **kwargs: calls.append(("codes", kwargs)),
    )

    service = PaymentService.__new__(PaymentService)
    service._send_licence_codes(
        {
            "payment": {
                "id": "pay-1",
                "contact_email": "bursar@example.com",
                "school_name": "Pytest School",
                "app_version": "1.7.0+1700",
                "kind": "new",
            },
            "codes": ["123456"],
            "plan": "Standard",
            "expires_at": datetime(2027, 11, 1, tzinfo=timezone.utc),
        }
    )

    assert [name for name, _ in calls] == ["receipt"]
    assert calls[0][1]["plan"] == "Standard"
    assert calls[0][1]["renewed"] is False
    assert "codes" not in calls[0][1]
