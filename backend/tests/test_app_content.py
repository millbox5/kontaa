"""Dashboard illustration and announcements pushed from the admin panel."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.settings import settings

ADMIN = {"X-Admin-Token": "content-test-token", "X-Admin-Actor": "ops@kontaa.test"}
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
SVG = b'<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>'


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "content_dir", str(tmp_path / "content"))
    monkeypatch.setattr(settings, "licence_admin_token", ADMIN["X-Admin-Token"])
    import app.main as m

    return TestClient(m.app)


def upload(client, data: bytes, content_type: str = "image/png", alt: str = ""):
    return client.put(
        f"/api/v1/admin/content/illustration?alt={alt}",
        content=data,
        headers={**ADMIN, "Content-Type": content_type},
    )


def announce(client, **body):
    payload = {"translations": {"en": {"title": "Hello", "body": "World"}}, **body}
    return client.post("/api/v1/admin/content/announcements", json=payload, headers=ADMIN)


def test_nothing_published_yet(client):
    body = client.get("/api/v1/app/content").json()
    assert body == {"illustration": None, "announcements": [], "surveys": [], "refreshSeconds": 60}
    assert client.get("/api/v1/app/illustration").status_code == 404


def test_admin_routes_need_the_token(client):
    assert client.get("/api/v1/admin/content").status_code == 401
    assert client.put("/api/v1/admin/content/illustration", content=PNG).status_code == 401
    assert client.post("/api/v1/admin/content/announcements", json={}).status_code == 401


def test_illustration_upload_replace_hide_and_delete(client, tmp_path):
    first = upload(client, PNG, alt="Pupils counting books").json()
    assert first["format"] == "png" and first["alt"] == "Pupils counting books"

    app = client.get("/api/v1/app/content").json()["illustration"]
    assert app["version"] == first["version"] and app["path"].endswith(first["version"])
    image = client.get(app["path"])
    assert image.status_code == 200 and image.content == PNG
    assert "immutable" in image.headers["cache-control"]
    assert image.headers["content-type"] == "image/png"

    second = upload(client, SVG, "image/svg+xml").json()
    assert second["format"] == "svg" and second["version"] != first["version"]
    assert second["alt"] == "Pupils counting books"  # kept when not given again
    files = sorted(p.name for p in (tmp_path / "content").glob("illustration-*"))
    assert files == [f"illustration-{second['version']}.svg"]  # old file removed

    client.patch("/api/v1/admin/content/illustration", json={"enabled": False}, headers=ADMIN)
    assert client.get("/api/v1/app/content").json()["illustration"] is None

    client.delete("/api/v1/admin/content/illustration", headers=ADMIN)
    assert client.get("/api/v1/admin/content", headers=ADMIN).json()["illustration"] is None


def test_illustration_rejects_non_images_and_scripted_svg(client):
    assert upload(client, b"just text", "text/plain").status_code == 415
    evil = b'<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'
    assert upload(client, evil, "image/svg+xml").status_code == 400
    assert upload(client, b"", "image/png").status_code == 400


def test_announcement_languages_and_fallback(client):
    created = announce(
        client,
        kind="update",
        translations={
            "en": {"title": "New version", "body": "Version 1.8 is out."},
            "rw": {"title": "Verisiyo nshya", "body": "Verisiyo 1.8 yasohotse."},
            "fr": {"title": "", "body": ""},  # empty languages are dropped
        },
        defaultLanguage="rw",
        linkUrl="https://kontaa.rw/news",
        linkLabel="Read more",
    ).json()
    assert created["state"] == "live" and created["defaultLanguage"] == "rw"
    assert set(created["translations"]) == {"en", "rw"}

    live = client.get("/api/v1/app/content").json()["announcements"]
    assert [a["id"] for a in live] == [created["id"]]
    assert live[0]["translations"]["rw"]["title"] == "Verisiyo nshya"
    assert live[0]["linkUrl"] == "https://kontaa.rw/news"


def test_announcement_targeting_schedule_and_pause(client):
    now = datetime.now(timezone.utc)
    school_only = announce(client, schoolCode="GS-KIGALI").json()
    later = announce(client, startsAt=(now + timedelta(hours=2)).isoformat()).json()
    ended = announce(
        client,
        startsAt=(now - timedelta(days=2)).isoformat(),
        endsAt=(now - timedelta(days=1)).isoformat(),
    ).json()
    assert later["state"] == "scheduled" and ended["state"] == "ended"

    assert client.get("/api/v1/app/content").json()["announcements"] == []
    ids = [a["id"] for a in client.get("/api/v1/app/content?school=gs-kigali").json()["announcements"]]
    assert ids == [school_only["id"]]

    paused = client.put(
        f"/api/v1/admin/content/announcements/{school_only['id']}",
        json={"active": False},
        headers=ADMIN,
    ).json()
    assert paused["state"] == "paused"
    assert client.get("/api/v1/app/content?school=GS-KIGALI").json()["announcements"] == []

    assert client.delete(f"/api/v1/admin/content/announcements/{later['id']}", headers=ADMIN).status_code == 200
    assert client.delete(f"/api/v1/admin/content/announcements/{later['id']}", headers=ADMIN).status_code == 404


@pytest.mark.parametrize(
    "body, message",
    [
        ({"translations": {}}, "at least one language"),
        ({"translations": {"english": {"title": "x"}}}, "not a language code"),
        ({"kind": "party"}, "style"),
        ({"linkUrl": "javascript:alert(1)"}, "http"),
        ({"startsAt": "2026-01-02T00:00:00Z", "endsAt": "2026-01-01T00:00:00Z"}, "after the start"),
    ],
)
def test_announcement_validation(client, body, message):
    r = announce(client, **body)
    assert r.status_code == 400 and message in r.json()["detail"]
