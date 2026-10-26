from __future__ import annotations

import hashlib
import time

import httpx
import pytest
from fastapi.testclient import TestClient

from app import release_admin
from app.main import app
from app.settings import settings

TOKEN = "admin-test-token"
H = {"X-Admin-Token": TOKEN}


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "releases_dir", str(tmp_path))
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    # No lifespan: these routes need no database.
    return TestClient(app)


def test_upload_is_offered_to_older_apps(client, tmp_path):
    body = b"pretend windows build" * 1000
    r = client.put(
        "/api/v1/admin/releases",
        params={"version": "1.6.0", "platform": "windows", "filename": "kontaa-windows-x64.zip"},
        content=body,
        headers=H,
    )
    assert r.status_code == 200, r.text
    assert r.json()["filename"] == "rssms-1.6.0-windows.zip"
    assert (tmp_path / "rssms-1.6.0-windows.zip").read_bytes() == body

    offer = client.get(
        "/api/v1/app/update", params={"platform": "windows", "currentVersion": "1.5.0+1500"}
    ).json()
    assert offer["upToDate"] is False
    assert offer["latestVersion"] == "1.6.0"
    assert offer["sha256"] == hashlib.sha256(body).hexdigest()

    listed = client.get("/api/v1/admin/releases", headers=H).json()["releases"]
    assert listed[0]["offered"] is True and listed[0]["platform"] == "windows"


def test_bad_uploads_are_refused(client):
    def put(**params):
        return client.put("/api/v1/admin/releases", params=params, content=b"x", headers=H)

    assert put(version="1.6", platform="windows", filename="a.zip").status_code == 400
    assert put(version="1.6.0", platform="windows", filename="a.apk").status_code == 400
    assert put(version="1.6.0", platform="symbian", filename="a.zip").status_code == 400
    assert client.put(
        "/api/v1/admin/releases",
        params={"version": "1.6.0", "platform": "android", "filename": "a.apk"},
        content=b"x",
    ).status_code == 401
    bad_sum = client.put(
        "/api/v1/admin/releases",
        params={"version": "1.6.0", "platform": "android", "filename": "a.apk", "sha256": "00"},
        content=b"x",
        headers=H,
    )
    assert bad_sum.status_code == 400


def test_download_from_a_url_publishes_the_build(client, tmp_path, monkeypatch):
    body = b"pretend linux build" * 1000
    url = "https://example.test/kontaa-linux-x64.tar.gz"

    def handler(request: httpx.Request) -> httpx.Response:
        assert str(request.url) == url
        return httpx.Response(
            200,
            headers={
                "content-length": str(len(body)),
                "content-type": "application/gzip",
            },
            content=body,
        )

    monkeypatch.setattr(release_admin, "download_transport", httpx.MockTransport(handler))
    started = client.post(
        "/api/v1/admin/releases/download",
        json={"url": url, "version": "2.0.0", "platform": "linux"},
        headers=H,
    )
    assert started.status_code == 200, started.text
    job_id = started.json()["jobId"]

    status = started.json()
    for _ in range(100):
        status = client.get(
            f"/api/v1/admin/releases/download/{job_id}", headers=H
        ).json()
        if status["state"] != "downloading":
            break
        time.sleep(0.02)

    assert status["state"] == "done", status
    assert status["filename"] == "rssms-2.0.0-linux.tar.gz"
    assert status["downloaded"] == len(body)
    assert (tmp_path / "rssms-2.0.0-linux.tar.gz").read_bytes() == body


def test_download_from_a_url_rejects_bad_input(client):
    bad = client.post(
        "/api/v1/admin/releases/download",
        json={"url": "file:///etc/passwd", "version": "2.0.0", "platform": "linux"},
        headers=H,
    )
    assert bad.status_code == 400
    missing = client.get("/api/v1/admin/releases/download/nope", headers=H)
    assert missing.status_code == 404


def test_delete_takes_a_build_out_of_the_offer(client, tmp_path):
    (tmp_path / "rssms-1.6.0-linux.tar.gz").write_bytes(b"x")
    assert client.delete("/api/v1/admin/releases/rssms-1.6.0-linux.tar.gz", headers=H).status_code == 200
    assert not (tmp_path / "rssms-1.6.0-linux.tar.gz").exists()
    assert client.delete("/api/v1/admin/releases/../etc/passwd", headers=H).status_code in (404, 405)


def test_import_from_a_github_release(client, tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "github_releases_repo", "acme/kontaa")
    monkeypatch.setattr(settings, "github_token", "ghp_test")
    seen_auth = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen_auth.append(request.headers.get("authorization"))
        if request.url.path == "/repos/acme/kontaa/releases/tags/v1.6.0":
            return httpx.Response(200, json={"assets": [
                {"name": "rssms-1.6.0-android.apk", "url": "https://api.github.com/assets/1"},
                {"name": "kontaa-android.aab", "url": "https://api.github.com/assets/2"},
                {"name": "checksums.txt", "url": "https://api.github.com/assets/3"},
            ]})
        if request.url.path == "/assets/1":
            assert request.headers["accept"] == "application/octet-stream"
            return httpx.Response(200, content=b"apk-bytes")
        return httpx.Response(404)

    monkeypatch.setattr(release_admin, "github_transport", httpx.MockTransport(handler))
    r = client.post("/api/v1/admin/releases/import", json={"tag": "1.6.0"}, headers=H)
    assert r.status_code == 200, r.text
    assert [x["filename"] for x in r.json()["imported"]] == ["rssms-1.6.0-android.apk"]
    assert (tmp_path / "rssms-1.6.0-android.apk").read_bytes() == b"apk-bytes"
    assert all(a == "Bearer ghp_test" for a in seen_auth)


def test_import_explains_missing_setup(client, monkeypatch):
    monkeypatch.setattr(settings, "github_releases_repo", "")
    r = client.post("/api/v1/admin/releases/import", json={"tag": "v1.6.0"}, headers=H)
    assert r.status_code == 503
    assert "GITHUB_RELEASES_REPO" in r.json()["detail"]
