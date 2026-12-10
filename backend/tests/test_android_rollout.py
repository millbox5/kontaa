from __future__ import annotations

import secrets

import pytest
from fastapi.testclient import TestClient

from app.settings import settings

ADMIN = {"X-Admin-Token": "android-rollout-test-token"}


@pytest.fixture()
def client(monkeypatch):
    values: dict[str, str] = {}
    monkeypatch.setattr(settings, "licence_admin_token", ADMIN["X-Admin-Token"])

    from app.services import runtime_config

    monkeypatch.setattr(runtime_config, "get", lambda name, default=None: values.get(name, default))
    monkeypatch.setattr(runtime_config, "set_many", lambda updates: values.update(updates))

    import app.main as main

    return TestClient(main.app)


def test_android_rollout_requires_admin_and_is_disabled_by_default(client):
    assert client.get("/api/v1/admin/settings/android-rollout").status_code == 401
    assert client.put(
        "/api/v1/admin/settings/android-rollout",
        json={"enabled": True},
    ).status_code == 401
    assert client.get(
        f"/api/v1/app/android-rollout/{secrets.token_urlsafe(32)}"
    ).status_code == 404

    response = client.get(
        "/api/v1/admin/settings/android-rollout",
        headers=ADMIN,
    )
    assert response.status_code == 200
    assert response.json() == {"enabled": False, "shareToken": None}


def test_enable_disable_and_rotate_public_rollout_link(client):
    enabled = client.put(
        "/api/v1/admin/settings/android-rollout",
        json={"enabled": True},
        headers=ADMIN,
    )
    assert enabled.status_code == 200
    state = enabled.json()
    assert state["enabled"] is True
    token = state["shareToken"]
    assert isinstance(token, str) and len(token) >= 32
    assert client.get(f"/api/v1/app/android-rollout/{token}").json() == {
        "enabled": True
    }

    disabled = client.put(
        "/api/v1/admin/settings/android-rollout",
        json={"enabled": False},
        headers=ADMIN,
    )
    assert disabled.json() == {"enabled": False, "shareToken": token}
    assert client.get(f"/api/v1/app/android-rollout/{token}").status_code == 404

    rotated = client.put(
        "/api/v1/admin/settings/android-rollout",
        json={"enabled": True, "rotateLink": True},
        headers=ADMIN,
    ).json()
    assert rotated["enabled"] is True
    assert rotated["shareToken"] != token
    assert client.get(f"/api/v1/app/android-rollout/{token}").status_code == 404
    assert client.get(
        f"/api/v1/app/android-rollout/{rotated['shareToken']}"
    ).status_code == 200
