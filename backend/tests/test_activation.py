from __future__ import annotations

from datetime import datetime, timezone
from types import SimpleNamespace

import pytest

from app.licensing.activation import ActivationError, ActivationService
from app.pocketbase import PocketBaseAuthError


class FakeStore:
    def __init__(self, *, active: bool = True, seats: int = 2) -> None:
        self.school = {
            "id": "school-1",
            "code": "RW-001",
            "licence_active": active,
            "licence_seats": seats,
            "licence_plan": "standard",
        }
        self.devices: list[dict] = []
        self.updated: list[dict] = []
        self.verified: list[tuple[str, str]] = []
        self.fail_auth = False

    def verify_user_token(self, user_id: str, token: str) -> dict:
        self.verified.append((user_id, token))
        if self.fail_auth:
            raise PocketBaseAuthError("bad token")
        return {"id": user_id, "school": "school-1"}

    def get_school(self, school_id: str) -> dict | None:
        return self.school if school_id == "school-1" else None

    def get_school_by_code(self, code: str) -> dict | None:
        return self.school if code == "RW-001" else None

    def find_device(self, school_id: str, install_id: str) -> dict | None:
        return next((d for d in self.devices if d["install_id"] == install_id), None)

    def count_computers(self, school_id: str) -> int:
        return len(
            [
                d
                for d in self.devices
                if d["status"] == "active" and d.get("kind") != "phone"
            ]
        )

    def upsert_device(self, **kwargs) -> dict:
        existing = self.find_device(kwargs["school_id"], kwargs["install_id"])
        if existing:
            existing.update(kwargs)
            return existing
        device = {**kwargs, "status": "active"}
        self.devices.append(device)
        return device

    def update_school_licence(self, school_id: str, **kwargs) -> dict:
        self.updated.append({"id": school_id, **kwargs})
        self.school["licence_active"] = kwargs["active"]
        self.school["licence_seats"] = kwargs["seats"]
        if kwargs.get("plan"):
            self.school["licence_plan"] = kwargs["plan"]
        return self.school


@pytest.fixture
def clock():
    return lambda: datetime(2026, 10, 28, 12, 0, tzinfo=timezone.utc)


def _check_in(service: ActivationService, **overrides):
    body = {
        "user_id": "user-1",
        "token": "user-token",
        "school_code": "RW-001",
        "install_id": "install-1",
        "machine_id": "machine-1",
        "device_label": "Bureau",
        "app_version": "1.7.0",
        "kind": "computer",
    }
    body.update(overrides)
    return service.check_in(**body)


def test_an_active_school_gets_a_seat_and_a_plan(clock):
    store = FakeStore()
    service = ActivationService(store, now=clock)

    result = _check_in(service)

    assert result["active"] is True
    assert result["seats"] == 2 and result["used"] == 1
    assert result["schoolCode"] == "RW-001" and result["plan"] == "standard"
    assert result["serverTime"] == "2026-10-28T12:00:00Z"
    assert store.devices[0]["status"] == "active"
    assert store.devices[0]["kind"] == "computer"
    assert store.verified == [("user-1", "user-token")]


def test_an_inactive_school_is_refused_without_taking_a_seat(clock):
    store = FakeStore(active=False)
    result = _check_in(ActivationService(store, now=clock))

    assert result["active"] is False
    assert result["reason"] == "inactive"
    assert result["seats"] == 2 and result["used"] == 0
    assert result["plan"] == "standard"
    assert store.devices == []


def test_a_new_computer_is_refused_when_every_seat_is_taken(clock):
    store = FakeStore(seats=1)
    service = ActivationService(store, now=clock)
    assert _check_in(service)["active"] is True

    result = _check_in(service, install_id="install-2", machine_id="machine-2")

    assert result["active"] is False
    assert result["reason"] == "seat_limit"
    assert result["seats"] == 1 and result["used"] == 1
    assert len(store.devices) == 1


def test_a_known_computer_keeps_working_when_the_seats_are_full(clock):
    store = FakeStore(seats=1)
    service = ActivationService(store, now=clock)
    _check_in(service)

    again = _check_in(service, device_label="Bureau 2")

    assert again["active"] is True and again["used"] == 1
    assert store.devices[0]["device_label"] == "Bureau 2"


def test_a_removed_computer_stays_out(clock):
    store = FakeStore(seats=3)
    store.devices.append(
        {"school_id": "school-1", "install_id": "install-1", "status": "revoked"}
    )

    result = _check_in(ActivationService(store, now=clock))

    assert result["active"] is False
    assert result["reason"] == "device_revoked"
    assert store.devices[0]["status"] == "revoked"


def test_a_phone_does_not_use_a_computer_seat(clock):
    store = FakeStore(seats=1)
    service = ActivationService(store, now=clock)
    assert _check_in(service)["used"] == 1

    result = _check_in(
        service, install_id="phone-1", machine_id="phone", kind="phone"
    )

    assert result["active"] is True and result["used"] == 1
    assert len(store.devices) == 2


def test_an_account_without_a_school_is_refused(clock):
    store = FakeStore()

    class NoSchool(FakeStore):
        def verify_user_token(self, user_id: str, token: str) -> dict:
            return {"id": user_id}

    result = _check_in(ActivationService(NoSchool(), now=clock))
    assert result["active"] is False and result["reason"] == "no_school"
    assert store.devices == []


def test_a_bad_token_is_never_swallowed(clock):
    store = FakeStore()
    store.fail_auth = True
    with pytest.raises(PocketBaseAuthError):
        _check_in(ActivationService(store, now=clock))


def test_paying_turns_a_school_on(clock):
    store = FakeStore(active=False, seats=0)
    service = ActivationService(store, now=clock)

    result = service.activate_paid("RW-001", seats=4, plan="premium")

    assert result["active"] is True and result["seats"] == 4
    assert result["plan"] == "premium"
    assert store.school["licence_active"] is True
    assert store.updated == [
        {"id": "school-1", "active": True, "seats": 4, "plan": "premium"}
    ]


def test_a_renewal_never_takes_paid_seats_away(clock):
    store = FakeStore(active=True, seats=5)
    service = ActivationService(store, now=clock)

    result = service.activate_paid(
        "RW-001", seats=2, plan="standard", extend=True
    )

    assert result["seats"] == 5
    assert store.school["licence_seats"] == 5


def test_activating_an_unknown_school_is_an_error(clock):
    service = ActivationService(FakeStore(), now=clock)
    with pytest.raises(ActivationError):
        service.activate_paid("RW-999", seats=1, plan="basic")


def test_the_payment_helper_reports_the_plan_and_seats(monkeypatch):
    calls: list[dict] = []

    class FakeActivation:
        def __init__(self, store):
            self.store = store

        def activate_paid(self, code, **kwargs):
            calls.append({"code": code, **kwargs})
            return {"active": True}

    from app.payments import service as payments_service

    monkeypatch.setattr(payments_service.pocketbase, "enabled", lambda: True)
    monkeypatch.setattr(payments_service.pocketbase, "client", lambda: object())
    monkeypatch.setattr(payments_service, "ActivationService", FakeActivation)

    service = payments_service.PaymentService.__new__(payments_service.PaymentService)
    service.plans = SimpleNamespace(
        get=lambda code: SimpleNamespace(code="standard", seats=3),
        default=lambda: SimpleNamespace(code="basic", seats=1),
    )
    service._activate_in_pocketbase(
        {"id": "pay-1", "school_code": "RW-001", "plan_code": "standard", "seats": 2},
        extend=False,
    )

    assert calls == [
        {"code": "RW-001", "seats": 2, "plan": "standard", "extend": False}
    ]


def test_the_pocketbase_token_id_wins_over_the_local_user_id():
    import base64
    import json

    from app.api.licence import _token_user_id

    payload = base64.urlsafe_b64encode(
        json.dumps({"id": "pb-user-1", "collectionId": "users"}).encode()
    ).decode().rstrip("=")

    assert _token_user_id(f"header.{payload}.signature") == "pb-user-1"
    assert _token_user_id("not-a-token") == ""


def test_the_check_in_route_uses_the_signed_token(monkeypatch, clock):
    import base64
    import json

    from app import pocketbase
    from app.api import licence as licence_api
    from app.models.wire import WpLicenceCheckInBody

    store = FakeStore()
    monkeypatch.setattr(pocketbase, "enabled", lambda: True)
    monkeypatch.setattr(pocketbase, "client", lambda: store)
    payload = base64.urlsafe_b64encode(
        json.dumps({"id": "pb-user-1"}).encode()
    ).decode().rstrip("=")

    body = WpLicenceCheckInBody(
        schoolCode="RW-001",
        installId="install-1",
        machineId="machine-1",
        deviceLabel="Bureau",
        appVersion="1.7.0",
        userId="local-user-id",
    )
    result = licence_api.licence_checkin(
        body, authorization=f"Bearer header.{payload}.signature"
    )

    assert result.active is True and result.used == 1
    assert store.verified[0][0] == "pb-user-1"
    assert store.devices[0]["install_id"] == "install-1"
