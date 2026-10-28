from __future__ import annotations

import json

import httpx

from app.pocketbase import PocketBaseClient


def _client(handler) -> PocketBaseClient:
    return PocketBaseClient(
        base_url="https://pb.test",
        admin_email="admin@test",
        admin_password="secret",
        transport=httpx.MockTransport(handler),
    )


def test_schema_repairs_the_school_and_creates_a_private_devices_collection():
    seen: list[dict] = []
    devices_created = False

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal devices_created
        path = request.url.path
        if path.endswith("/auth-with-password"):
            return httpx.Response(200, json={"token": "admin-token"})
        if request.method == "GET" and path == "/api/collections/schools":
            return httpx.Response(200, json={"id": "schools-id", "fields": []})
        if request.method == "PATCH" and path == "/api/collections/schools-id":
            seen.append({"schools": json.loads(request.content)})
            return httpx.Response(200, json={})
        if request.method == "GET" and path == "/api/collections/licence_devices":
            if not devices_created:
                return httpx.Response(404, json={"message": "not found"})
            return httpx.Response(
                200,
                json={
                    "id": "devices-id",
                    "fields": [{"name": "id"}],
                    "listRule": None,
                    "viewRule": None,
                    "createRule": None,
                    "updateRule": None,
                    "deleteRule": None,
                },
            )
        if request.method == "POST" and path == "/api/collections":
            devices_created = True
            seen.append({"create": json.loads(request.content)})
            return httpx.Response(200, json={})
        if request.method == "PATCH" and path == "/api/collections/devices-id":
            seen.append({"devices": json.loads(request.content)})
            return httpx.Response(200, json={})
        return httpx.Response(500, json={"path": path, "method": request.method})

    client = _client(handler)
    client.ensure_schema()
    client.ensure_schema()  # cached

    assert len(seen) == 3
    school_names = {field["name"] for field in seen[0]["schools"]["fields"]}
    assert school_names == {"licence_active", "licence_seats", "licence_plan"}

    created = seen[1]["create"]
    assert created["name"] == "licence_devices"
    assert created["listRule"] is None and created["deleteRule"] is None
    assert {field["name"] for field in created["fields"]} >= {
        "school",
        "install_id",
        "status",
    }
    device_names = {field["name"] for field in seen[2]["devices"]["fields"]}
    assert device_names >= {
        "school",
        "install_id",
        "machine_id",
        "device_label",
        "app_version",
        "kind",
        "status",
        "last_seen_at",
    }


def test_the_user_token_is_checked_without_the_admin_login():
    calls: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request)
        return httpx.Response(
            200,
            json={"id": "user-1", "school": "school-1"},
        )

    client = _client(handler)
    user = client.verify_user_token("user-1", "user-token")

    assert user["school"] == "school-1"
    assert calls[0].headers["authorization"] == "user-token"
    assert "/api/collections/users/records/user-1" in str(calls[0].url)


def test_a_bad_user_token_is_an_auth_error():
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(401, json={"message": "unauthorized"})

    client = _client(handler)
    try:
        client.verify_user_token("user-1", "stale")
    except Exception as exc:
        assert exc.__class__.__name__ == "PocketBaseAuthError"
    else:
        raise AssertionError("a stale token must not be accepted")
