"""Refused check-ins become support issues the panel can show and fix.

The apps are never touched: the licensing server already answers every
refusal, and these tests pin what it now writes down and that writing it down
can never change the answer a computer gets.
"""

from __future__ import annotations

import base64
import json
from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

from app.licensing.activation import ActivationError, ActivationService
from app.licensing.issues import (
    IssueReport,
    IssueStoreUnavailable,
    issue_key,
)
from app.pocketbase import PocketBaseAuthError
from test_activation import FakeStore


class Recorder:
    def __init__(self) -> None:
        self.reports: list[IssueReport] = []
        self.closed: list[str] = []

    def record(self, report: IssueReport) -> None:
        self.reports.append(report)

    def resolve_device(self, install_id: str) -> None:
        self.closed.append(install_id)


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
        "device_label": "DESKTOP-BUREAU",
        "app_version": "1.7.0",
        "kind": "computer",
        "ip": "41.186.0.9",
    }
    body.update(overrides)
    return service.check_in(**body)


def test_an_inactive_school_leaves_an_issue_with_the_device_details(clock):
    recorder = Recorder()
    store = FakeStore(active=False)

    result = _check_in(ActivationService(store, now=clock, issues=recorder))

    assert result["active"] is False and result["reason"] == "inactive"
    [report] = recorder.reports
    assert report.reason == "inactive"
    assert report.school_id == "school-1" and report.school_code == "RW-001"
    assert report.install_id == "install-1" and report.device_label == "DESKTOP-BUREAU"
    assert report.app_version == "1.7.0" and report.kind == "computer"
    assert report.ip == "41.186.0.9" and report.user_id == "user-1"
    assert report.seats == 2 and report.seats_used == 0
    assert "not active" in report.message
    assert recorder.closed == []


def test_a_full_seat_list_is_recorded_with_the_numbers(clock):
    recorder = Recorder()
    store = FakeStore(seats=1)
    _check_in(ActivationService(store, now=clock), install_id="other", device_label="OTHER")

    result = _check_in(ActivationService(store, now=clock, issues=recorder))

    assert result["reason"] == "seat_limit"
    [report] = recorder.reports
    assert (report.reason, report.seats, report.seats_used) == ("seat_limit", 1, 1)


def test_a_removed_computer_is_recorded(clock):
    recorder = Recorder()
    store = FakeStore()
    _check_in(ActivationService(store, now=clock))
    store.devices[0]["status"] = "revoked"

    result = _check_in(ActivationService(store, now=clock, issues=recorder))

    assert result["reason"] == "device_revoked"
    assert [r.reason for r in recorder.reports] == ["device_revoked"]


def test_an_account_without_a_school_is_recorded_with_the_code_it_sent(clock):
    recorder = Recorder()
    store = FakeStore()
    store.verify_user_token = lambda user_id, token: {"id": user_id, "school": ""}  # type: ignore[method-assign]

    result = _check_in(
        ActivationService(store, now=clock, issues=recorder), school_code="RW-777"
    )

    assert result["reason"] == "no_school"
    [report] = recorder.reports
    assert report.reason == "no_school" and report.school_code == "RW-777"
    assert report.school_id == ""


def test_a_school_record_that_vanished_is_recorded_and_still_raises(clock):
    recorder = Recorder()
    store = FakeStore()
    store.get_school = lambda school_id: None  # type: ignore[method-assign]

    with pytest.raises(ActivationError):
        _check_in(ActivationService(store, now=clock, issues=recorder))

    assert [r.reason for r in recorder.reports] == ["school_missing"]


def test_a_successful_check_in_closes_that_computers_issues(clock):
    recorder = Recorder()
    store = FakeStore()

    result = _check_in(ActivationService(store, now=clock, issues=recorder))

    assert result["active"] is True
    assert recorder.reports == []
    assert recorder.closed == ["install-1"]


def test_nothing_is_recorded_before_the_token_is_verified(clock):
    recorder = Recorder()
    store = FakeStore(active=False)
    store.fail_auth = True

    with pytest.raises(PocketBaseAuthError):
        _check_in(ActivationService(store, now=clock, issues=recorder))

    assert recorder.reports == [] and recorder.closed == []


def test_a_broken_recorder_never_changes_the_answer(clock):
    class Broken:
        def record(self, report):
            raise RuntimeError("database is down")

        def resolve_device(self, install_id):
            raise RuntimeError("database is down")

    refused = _check_in(ActivationService(FakeStore(active=False), now=clock, issues=Broken()))
    accepted = _check_in(ActivationService(FakeStore(), now=clock, issues=Broken()))

    assert refused["reason"] == "inactive"
    assert accepted["active"] is True


def test_the_same_computer_and_reason_share_one_key():
    first = IssueReport(reason="inactive", school_code="RW-001", install_id="a")
    again = IssueReport(reason="inactive", school_code="rw-001 ", install_id="a", message="x")
    other_reason = IssueReport(reason="seat_limit", school_code="RW-001", install_id="a")
    other_device = IssueReport(reason="inactive", school_code="RW-001", install_id="b")

    assert issue_key(first) == issue_key(again)
    assert issue_key(first) not in {issue_key(other_reason), issue_key(other_device)}


# ----------------------------------------------------------------- HTTP layer


class FakeIssueStore:
    def __init__(self) -> None:
        self.recorded: list[IssueReport] = []
        self.closed: list[str] = []
        self.statuses: list[tuple] = []
        self.resolved_schools: list[tuple] = []
        self.unavailable = False
        self.known = {7}

    def record(self, report):
        self.recorded.append(report)

    def resolve_device(self, install_id):
        self.closed.append(install_id)

    def list(self, *, status="open", limit=200):
        if self.unavailable:
            raise IssueStoreUnavailable("MySQL is not configured on the licensing server.")
        return {"issues": [{"id": 7, "reason": "inactive"}], "counts": {"open": 1}}

    def set_status(self, issue_id, *, status, actor, resolution=""):
        self.statuses.append((issue_id, status, actor, resolution))
        return issue_id in self.known

    def resolve_school(self, school_code, *, reasons, actor, resolution):
        self.resolved_schools.append((school_code, reasons, actor, resolution))
        return 3


@pytest.fixture
def api(monkeypatch):
    from app.api import licence as licence_api
    from app.main import app
    from app.settings import settings

    store = FakeIssueStore()
    monkeypatch.setattr(licence_api, "_issues", lambda: store)
    monkeypatch.setattr(settings, "licence_admin_token", "secret-token")
    return TestClient(app), store


ADMIN = {"X-Admin-Token": "secret-token", "X-Admin-Actor": "ops@example.com"}


def test_the_issue_endpoints_need_the_admin_token(api):
    client, _ = api

    assert client.get("/api/v1/admin/support-issues").status_code == 401
    assert (
        client.get("/api/v1/admin/support-issues", headers={"X-Admin-Token": "nope"}).status_code
        == 401
    )
    assert (
        client.post(
            "/api/v1/admin/support-issues/7/status", json={"status": "resolved"}
        ).status_code
        == 401
    )
    assert (
        client.post(
            "/api/v1/admin/support-issues/resolve-school", json={"schoolCode": "RW-001"}
        ).status_code
        == 401
    )


def test_the_panel_can_list_and_close_issues(api):
    client, store = api

    listed = client.get("/api/v1/admin/support-issues?status=open", headers=ADMIN)
    assert listed.status_code == 200
    assert listed.json()["counts"] == {"open": 1}

    done = client.post(
        "/api/v1/admin/support-issues/7/status",
        headers=ADMIN,
        json={"status": "dismissed", "resolution": "Test school"},
    )
    assert done.status_code == 200
    assert store.statuses == [(7, "dismissed", "ops@example.com", "Test school")]

    missing = client.post(
        "/api/v1/admin/support-issues/99/status", headers=ADMIN, json={"status": "resolved"}
    )
    assert missing.status_code == 404

    invalid = client.post(
        "/api/v1/admin/support-issues/7/status", headers=ADMIN, json={"status": "banana"}
    )
    assert invalid.status_code == 422


def test_admin_session_bearer_authenticates_the_support_issue_routes(api, monkeypatch):
    from app.api import admin_auth

    client, store = api
    principal = admin_auth.AdminPrincipal(
        id="admin-id",
        email="operator@example.com",
        full_name="Operator",
        permissions=("issues.manage",),
        is_owner=False,
    )
    monkeypatch.setattr(admin_auth, "require_admin", lambda _authorization: principal)
    headers = {"Authorization": "Bearer admin-session-token"}

    listed = client.get("/api/v1/admin/support-issues", headers=headers)
    updated = client.post(
        "/api/v1/admin/support-issues/7/status",
        headers=headers,
        json={"status": "resolved", "resolution": "Backend session"},
    )

    assert listed.status_code == 200
    assert updated.status_code == 200
    assert store.statuses == [(7, "resolved", "operator@example.com", "Backend session")]


def test_closing_a_school_reports_how_many_were_closed(api):
    client, store = api

    done = client.post(
        "/api/v1/admin/support-issues/resolve-school",
        headers=ADMIN,
        json={"schoolCode": "RW-001", "reasons": ["inactive"], "resolution": "Activated"},
    )

    assert done.status_code == 200 and done.json() == {"closed": 3}
    assert store.resolved_schools == [("RW-001", ["inactive"], "ops@example.com", "Activated")]


def test_an_unreachable_issue_table_is_a_503_not_a_crash(api):
    client, store = api
    store.unavailable = True

    response = client.get("/api/v1/admin/support-issues", headers=ADMIN)

    assert response.status_code == 503
    assert "MySQL" in response.json()["detail"]


def test_a_refused_check_in_over_http_records_the_clients_address(api, monkeypatch):
    from app import pocketbase

    client, store = api
    school = FakeStore(active=False)
    monkeypatch.setattr(pocketbase, "enabled", lambda: True)
    monkeypatch.setattr(pocketbase, "client", lambda: school)
    payload = (
        base64.urlsafe_b64encode(json.dumps({"id": "pb-user-1"}).encode()).decode().rstrip("=")
    )

    response = client.post(
        "/api/v1/licence/checkin",
        headers={
            "Authorization": f"Bearer header.{payload}.signature",
            "X-Forwarded-For": "41.186.7.7, 10.0.0.1",
        },
        json={
            "schoolCode": "RW-001",
            "installId": "install-9",
            "machineId": "machine-9",
            "deviceLabel": "LAPTOP-BURSAR",
            "appVersion": "1.7.1",
            "kind": "computer",
            "userId": "local",
        },
    )

    assert response.status_code == 200
    assert response.json()["active"] is False and response.json()["reason"] == "inactive"
    [report] = store.recorded
    assert report.ip == "41.186.7.7"
    assert report.install_id == "install-9" and report.device_label == "LAPTOP-BURSAR"
