from __future__ import annotations

import json
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from fastapi.testclient import TestClient

from app import play_admin, play_credentials
from app.main import app
from app.settings import settings

TOKEN = "admin-test-token"
H = {"X-Admin-Token": TOKEN}

LISTING = {
    "track": "internal",
    "release_status": "draft",
    "title": "Kontaa School Stock",
    "short_description": "Offline-first stock management.",
    "full_description": "Full description for the store.",
    "release_notes": "Bug fixes.",
    "generate_screenshots": "true",
}


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    monkeypatch.setattr(settings, "github_releases_repo", "acme/kontaa")
    monkeypatch.setattr(settings, "github_token", "ghp_test")
    monkeypatch.setattr(settings, "github_play_workflow", "play.yml")
    monkeypatch.setattr(settings, "github_play_ref", "main")
    # No lifespan: these routes need no database.
    return TestClient(app)


def test_status_says_where_the_workflow_runs(client):
    r = client.get("/api/v1/admin/play", headers=H)
    assert r.status_code == 200, r.text
    assert r.json() == {
        "configured": True,
        "repo": "acme/kontaa",
        "workflow": "play.yml",
        "ref": "main",
    }


def test_dispatch_sends_the_listing_to_github(client, monkeypatch):
    seen: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(204)

    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(handler))
    r = client.post("/api/v1/admin/play/publish", json=LISTING, headers=H)
    assert r.status_code == 200, r.text
    assert r.json()["workflow"] == "play.yml"
    assert r.json()["ref"] == "main"
    assert r.json()["url"] == "https://github.com/acme/kontaa/actions/workflows/play.yml"

    assert len(seen) == 1
    request = seen[0]
    assert request.method == "POST"
    assert str(request.url) == (
        "https://api.github.com/repos/acme/kontaa/actions/workflows/play.yml/dispatches"
    )
    assert request.headers["authorization"] == "Bearer ghp_test"
    body = json.loads(request.content)
    assert body["ref"] == "main"
    assert body["inputs"] == LISTING


def test_a_bad_listing_never_reaches_github(client, monkeypatch):
    def handler(request: httpx.Request) -> httpx.Response:  # pragma: no cover
        raise AssertionError("GitHub should not be called")

    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(handler))

    long_title = dict(LISTING, title="x" * 31)
    r = client.post("/api/v1/admin/play/publish", json=long_title, headers=H)
    assert r.status_code == 400
    assert "30" in r.json()["detail"]

    blank = dict(LISTING, short_description="  ")
    r = client.post("/api/v1/admin/play/publish", json=blank, headers=H)
    assert r.status_code == 400
    assert "Short description is required." in r.json()["detail"]

    bad_track = dict(LISTING, track="everywhere")
    assert client.post(
        "/api/v1/admin/play/publish", json=bad_track, headers=H
    ).status_code == 400

    bad_screenshots = dict(LISTING, generate_screenshots="maybe")
    assert client.post(
        "/api/v1/admin/play/publish", json=bad_screenshots, headers=H
    ).status_code == 400


def test_publishing_explains_missing_setup(client, monkeypatch):
    monkeypatch.setattr(settings, "github_releases_repo", "")
    status = client.get("/api/v1/admin/play", headers=H).json()
    assert status["configured"] is False

    r = client.post("/api/v1/admin/play/publish", json=LISTING, headers=H)
    assert r.status_code == 503
    assert "GITHUB_RELEASES_REPO" in r.json()["detail"]

    monkeypatch.setattr(settings, "github_releases_repo", "acme/kontaa")
    monkeypatch.setattr(settings, "github_token", "")
    r = client.post("/api/v1/admin/play/publish", json=LISTING, headers=H)
    assert r.status_code == 503
    assert "GITHUB_TOKEN" in r.json()["detail"]


def test_the_admin_token_is_required(client):
    assert client.get("/api/v1/admin/play").status_code == 401
    assert client.post("/api/v1/admin/play/publish", json=LISTING).status_code == 401
    assert client.get("/api/v1/admin/play/runs").status_code == 401
    assert client.post("/api/v1/admin/play/oauth/start").status_code == 401


def configure_oauth(monkeypatch):
    monkeypatch.setattr(settings, "google_play_oauth_client_id", "oauth-client-id")
    monkeypatch.setattr(settings, "google_play_oauth_client_secret", "oauth-client-secret")
    monkeypatch.setattr(
        settings,
        "google_play_oauth_redirect_uri",
        "https://api.example.com/api/v1/admin/play/oauth/callback",
    )
    monkeypatch.setattr(settings, "google_play_oauth_return_url", "https://admin.example.com/play")
    monkeypatch.setattr(settings, "google_play_oauth_state_secret", "s" * 40)


def test_oauth_start_is_authenticated_and_returns_google_consent_url(client, monkeypatch):
    configure_oauth(monkeypatch)
    r = client.post("/api/v1/admin/play/oauth/start", headers=H)
    assert r.status_code == 200, r.text
    parsed = urlparse(r.json()["url"])
    query = parse_qs(parsed.query)
    assert parsed.netloc == "accounts.google.com"
    assert query["client_id"] == ["oauth-client-id"]
    assert query["redirect_uri"] == [
        "https://api.example.com/api/v1/admin/play/oauth/callback"
    ]
    assert query["scope"] == ["https://www.googleapis.com/auth/androidpublisher"]
    assert query["access_type"] == ["offline"]
    assert query["prompt"] == ["consent"]
    assert play_admin.verify_oauth_state(query["state"][0])


def test_oauth_callback_saves_only_the_refresh_credentials_and_redirects(client, monkeypatch):
    configure_oauth(monkeypatch)
    started = client.post("/api/v1/admin/play/oauth/start", headers=H)
    state = parse_qs(urlparse(started.json()["url"]).query)["state"][0]
    saved: dict[str, str] = {}

    async def save_credentials(values: dict[str, str]):
        saved.update(values)

    def google_handler(request: httpx.Request) -> httpx.Response:
        assert request.url == "https://oauth2.googleapis.com/token"
        form = parse_qs(request.content.decode())
        assert form["code"] == ["single-use-code"]
        assert form["client_id"] == ["oauth-client-id"]
        return httpx.Response(
            200,
            json={
                "scope": "https://www.googleapis.com/auth/androidpublisher",
                "refresh_token": "private-refresh-token",
            },
        )

    monkeypatch.setattr(play_admin, "oauth_transport", httpx.MockTransport(google_handler))
    monkeypatch.setattr(play_credentials, "save_credentials", save_credentials)
    r = client.get(
        "/api/v1/admin/play/oauth/callback",
        params={"code": "single-use-code", "state": state},
        follow_redirects=False,
    )
    assert r.status_code == 303
    assert r.headers["location"] == "https://admin.example.com/play?google=connected"
    stored = json.loads(saved["oauth_credentials_json"])
    assert stored == {
        "client_id": "oauth-client-id",
        "client_secret": "oauth-client-secret",
        "refresh_token": "private-refresh-token",
    }


def test_oauth_callback_rejects_an_invalid_state(client, monkeypatch):
    configure_oauth(monkeypatch)
    r = client.get(
        "/api/v1/admin/play/oauth/callback",
        params={"code": "single-use-code", "state": "forged"},
        follow_redirects=False,
    )
    assert r.status_code == 303
    assert r.headers["location"] == "https://admin.example.com/play?google=failed"


def test_recent_runs_are_mapped_for_the_panel(client, monkeypatch):
    def handler(request: httpx.Request) -> httpx.Response:
        assert request.url.path == "/repos/acme/kontaa/actions/workflows/play.yml/runs"
        assert request.url.params["per_page"] == "5"
        return httpx.Response(
            200,
            json={
                "workflow_runs": [
                    {
                        "id": 99,
                        "run_number": 7,
                        "status": "completed",
                        "conclusion": "success",
                        "event": "workflow_dispatch",
                        "head_branch": "main",
                        "display_title": "Play Store",
                        "created_at": "2026-10-31T10:00:00Z",
                        "updated_at": "2026-10-31T10:10:00Z",
                        "html_url": "https://github.com/acme/kontaa/actions/runs/99",
                    }
                ]
            },
        )

    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(handler))
    r = client.get("/api/v1/admin/play/runs", params={"limit": 5}, headers=H)
    assert r.status_code == 200, r.text
    run = r.json()["runs"][0]
    assert run["runNumber"] == 7
    assert run["conclusion"] == "success"
    assert run["branch"] == "main"
    assert run["url"].endswith("/runs/99")
