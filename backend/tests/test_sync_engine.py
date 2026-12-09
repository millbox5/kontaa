"""End-to-end tests for the Python sync/auth engine (the PocketBase port).

These need a reachable MySQL (the same one the app uses locally); they run
against a dedicated scratch database so they never touch real data, and skip
cleanly when MySQL is not configured.
"""

from __future__ import annotations

import uuid

import pytest

from app import db
from app.settings import settings

pytestmark = pytest.mark.skipif(
    not (db.enabled() and db.ping()), reason="MySQL is not reachable"
)


@pytest.fixture(scope="module")
def client():
    from fastapi.testclient import TestClient

    settings.mysql_database = "rssms_engine_pytest"
    assert db.ensure_schema()
    import app.main as m

    return TestClient(m.app)


def _signup(client) -> tuple[str, dict, dict]:
    email = f"admin_{uuid.uuid4().hex[:8]}@example.com"
    r = client.post(
        "/api/rssms/school-signup",
        json={
            "name": "Pytest School",
            "full_name": "Head",
            "email": email,
            "password": "password123",
            "client_id": str(uuid.uuid4()),
        },
    )
    assert r.status_code == 200, r.text
    r = client.post(
        "/api/collections/users/auth-with-password",
        json={"identity": email, "password": "password123"},
    )
    assert r.status_code == 200, r.text
    body = r.json()
    return email, body["record"], {"Authorization": f"Bearer {body['token']}"}


def test_signup_signin_and_permissions(client):
    email, record, _headers = _signup(client)
    assert record["role"] == "school_admin"
    assert record["school"]
    assert "inventory.create" in record["permissions"]
    # account-exists reports a known, password-set account
    r = client.post("/api/rssms/account-exists", json={"email": email})
    assert r.json() == {"exists": True, "needsPassword": False}


def test_wrong_password_rejected(client):
    email, _record, _headers = _signup(client)
    r = client.post(
        "/api/collections/users/auth-with-password",
        json={"identity": email, "password": "nope"},
    )
    assert r.status_code == 400


def test_push_pull_roundtrip_and_relation(client):
    _email, _record, headers = _signup(client)
    cat, item = str(uuid.uuid4()), str(uuid.uuid4())
    push = {
        "installId": "inst-a",
        "records": [
            {
                "entity": "categories",
                "id": cat,
                "operation": "create",
                "payload": {"id": cat, "code": "C1", "name": "Books", "is_active": True},
            },
            {
                "entity": "items",
                "id": item,
                "operation": "create",
                "payload": {
                    "id": item,
                    "code": "I1",
                    "name": "Atlas",
                    "category_id": cat,
                    "unit": "piece",
                    "unit_cost": 250.0,
                    "is_active": True,
                },
            },
        ],
    }
    r = client.post("/api/v1/sync/push", json=push, headers=headers)
    assert r.status_code == 200, r.text
    assert all(x["status"] == "accepted" for x in r.json()["results"])

    r = client.get(
        "/api/v1/sync/pull", params={"installId": "inst-a", "schema": 5}, headers=headers
    )
    assert r.status_code == 200, r.text
    recs = r.json()["records"]
    assert any(c["id"] == cat for c in recs.get("categories", []))
    pulled_item = next(i for i in recs["items"] if i["id"] == item)
    assert pulled_item["category_id"] == cat
    assert pulled_item["unit_cost"] == 250.0  # admin sees cost


def test_unauthenticated_sync_refused(client):
    r = client.get("/api/v1/sync/pull", params={"installId": "x"})
    assert r.status_code == 401


def test_deactivation_blocks_sync_but_me_reports_it(client):
    _email, record, headers = _signup(client)
    admin_token = settings.licence_admin_token
    if not admin_token:
        pytest.skip("LICENCE_ADMIN_TOKEN not set")
    admin_headers = {"X-Admin-Token": admin_token}

    r = client.post(
        f"/api/v1/admin/schools/{record['school']}/deactivate", headers=admin_headers
    )
    assert r.status_code == 200 and r.json()["deactivated"] is True

    r = client.get("/api/v1/sync/pull", params={"installId": "x"}, headers=headers)
    assert r.status_code == 403

    r = client.get("/api/v1/auth/me", headers=headers)
    assert r.status_code == 200
    assert r.json()["deactivated"] is True
    assert r.json()["deactivatedScope"] == "school"

    # The panel's list shows the pause and the school's accounts.
    r = client.get("/api/v1/admin/schools", headers=admin_headers)
    row = next(s for s in r.json()["schools"] if s["code"] == record["school"])
    assert row["deactivated"] is True and row["users"] >= 1

    r = client.get("/api/v1/app/access", params={"school": record["school"]})
    assert r.json()["paused"] is True

    # Reactivating restores sync.
    client.post(
        f"/api/v1/admin/schools/{record['school']}/activate", headers=admin_headers
    )
    r = client.get("/api/v1/sync/pull", params={"installId": "x"}, headers=headers)
    assert r.status_code == 200
    r = client.get("/api/v1/app/access", params={"school": record["school"]})
    assert r.json()["paused"] is False


def test_account_deactivation_is_per_person(client):
    email, record, headers = _signup(client)
    admin_token = settings.licence_admin_token
    if not admin_token:
        pytest.skip("LICENCE_ADMIN_TOKEN not set")
    admin_headers = {"X-Admin-Token": admin_token, "X-Admin-Actor": "ops@test"}

    r = client.get(
        "/api/v1/admin/users", params={"q": email.split("@")[0]}, headers=admin_headers
    )
    assert r.status_code == 200
    users = r.json()["users"]
    assert [u["id"] for u in users] == [record["id"]]
    assert users[0]["schoolName"] == "Pytest School" and users[0]["deactivated"] is False

    r = client.post(f"/api/v1/admin/users/{record['id']}/deactivate", headers=admin_headers)
    assert r.status_code == 200 and r.json()["deactivated"] is True
    r = client.get("/api/v1/sync/pull", params={"installId": "x"}, headers=headers)
    assert r.status_code == 403
    me = client.get("/api/v1/auth/me", headers=headers).json()
    assert me["deactivated"] is True and me["deactivatedScope"] == "account"
    assert "deactivated" in me["deactivatedReason"]

    r = client.post(f"/api/v1/admin/users/{record['id']}/activate", headers=admin_headers)
    assert r.json()["deactivated"] is False
    me = client.get("/api/v1/auth/me", headers=headers).json()
    assert me["deactivated"] is False and me["deactivatedScope"] == ""

    r = client.post("/api/v1/admin/users/nope/deactivate", headers=admin_headers)
    assert r.status_code == 404


def test_seat_session_start_and_revoke(client):
    _email, _record, headers = _signup(client)
    r = client.post(
        "/api/v1/session/start",
        json={"installId": "inst-seat", "deviceLabel": "Front desk"},
        headers=headers,
    )
    assert r.status_code == 200, r.text
    session_id = r.json()["sessionId"]

    # Sync with a live seat works.
    seat_headers = {**headers, "X-Kontaa-Session": session_id}
    r = client.get("/api/v1/sync/pull", params={"installId": "inst-seat"}, headers=seat_headers)
    assert r.status_code == 200

    r = client.post("/api/v1/session/presence", headers=seat_headers)
    assert r.status_code == 200
    sessions = client.get("/api/v1/sessions", headers=headers).json()["sessions"]
    assert next(row for row in sessions if row["id"] == session_id)["active"] is True

    # Revoke it (admin has users.sessions); sync with that seat is then refused.
    r = client.post(f"/api/v1/sessions/{session_id}/revoke", headers=headers)
    assert r.status_code == 200
    r = client.get("/api/v1/sync/pull", params={"installId": "inst-seat"}, headers=seat_headers)
    assert r.status_code == 401
