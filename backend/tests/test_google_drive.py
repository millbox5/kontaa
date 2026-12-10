from __future__ import annotations

import hashlib
import json
import zipfile
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from fastapi.testclient import TestClient
from cryptography.fernet import Fernet

from app import google_drive
from app.settings import settings


@pytest.fixture()
def drive_config(monkeypatch):
    stored: dict[str, str] = {}
    key = Fernet.generate_key().decode()
    for name, value in {
        "google_drive_oauth_client_id": "drive-client-id",
        "google_drive_oauth_client_secret": "drive-client-secret",
        "google_drive_oauth_redirect_uri": "https://api.example.test/api/v1/admin/google-drive/oauth/callback",
        "google_drive_oauth_return_url": "https://admin.example.test/backups",
        "google_drive_oauth_state_secret": "s" * 40,
        "google_drive_backup_encryption_key": key,
    }.items():
        monkeypatch.setattr(settings, name, value)
    monkeypatch.setattr(
        google_drive.runtime_config,
        "get",
        lambda name, default=None: stored.get(name, default),
    )

    def set_many(values):
        for name, value in values.items():
            if value is None:
                stored.pop(name, None)
            else:
                stored[name] = str(value)

    monkeypatch.setattr(google_drive.runtime_config, "set_many", set_many)
    yield stored
    google_drive.http_transport = None


def test_oauth_state_is_signed_expiring_and_one_time(drive_config, monkeypatch):
    timestamp = 1_800_000_000
    monkeypatch.setattr(google_drive.time, "time", lambda: timestamp)
    state = google_drive._encode_state("nonce-value", timestamp, "s" * 40)
    assert google_drive._decode_state(state, "s" * 40) == "nonce-value"
    with pytest.raises(google_drive.DriveError):
        google_drive._decode_state(state, "x" * 40)
    monkeypatch.setattr(google_drive.time, "time", lambda: timestamp + 601)
    with pytest.raises(google_drive.DriveError, match="expired"):
        google_drive._decode_state(state, "s" * 40)


def test_oauth_saves_only_encrypted_refresh_token_and_account_email(drive_config):
    def handle(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/token":
            return httpx.Response(200, json={"access_token": "short-lived", "refresh_token": "long-lived"})
        if request.url.path.endswith("/userinfo"):
            return httpx.Response(200, json={"email": "operator@example.test"})
        return httpx.Response(404)

    google_drive.http_transport = httpx.MockTransport(handle)
    started = google_drive.start_oauth()
    state = parse_qs(urlparse(started["url"]).query)["state"][0]
    email = google_drive.finish_oauth(code="authorization-code", state=state, error=None)

    assert email == "operator@example.test"
    sealed = drive_config["google_drive_refresh_token"]
    assert sealed != "long-lived"
    assert google_drive._open_token(sealed) == "long-lived"
    assert drive_config["google_drive_email"] == email
    with pytest.raises(google_drive.DriveError, match="already been used"):
        google_drive.finish_oauth(code="authorization-code", state=state, error=None)


def test_encrypted_archive_authenticates_before_restore(tmp_path, drive_config):
    source = tmp_path / "source.zip"
    source.write_bytes(b"system backup bytes")
    encrypted = tmp_path / "backup.kbackup"
    decrypted = tmp_path / "restored.zip"

    google_drive._encrypt_file(source, encrypted)
    google_drive._decrypt_file(encrypted, decrypted)
    assert decrypted.read_bytes() == source.read_bytes()

    tampered = bytearray(encrypted.read_bytes())
    tampered[-20] ^= 0x01
    encrypted.write_bytes(tampered)
    with pytest.raises(google_drive.DriveError, match="integrity"):
        google_drive._decrypt_file(encrypted, decrypted)
    assert not decrypted.exists()


def test_full_archive_contains_mysql_pocketbase_and_volume_files(tmp_path, drive_config, monkeypatch):
    data_dir = tmp_path / "data"
    release_dir = tmp_path / "releases"
    data_dir.mkdir()
    release_dir.mkdir()
    (data_dir / "licences.json").write_text("{}", encoding="utf-8")
    (release_dir / "kontaa.apk").write_bytes(b"release")
    monkeypatch.setattr(settings, "backup_data_dir", str(data_dir))
    monkeypatch.setattr(settings, "releases_dir", str(release_dir))
    monkeypatch.setattr(google_drive.db, "enabled", lambda: True)
    monkeypatch.setattr(google_drive.pocketbase, "enabled", lambda: True)

    def dump_mysql(target: Path):
        target.mkdir()
        (target / "schools.jsonl").write_text('["A"]\n', encoding="utf-8")
        (target / "schools.sql").write_text("CREATE TABLE schools", encoding="utf-8")
        return {
            "tables": [
                {
                    "name": "schools",
                    "columns": ["code"],
                    "rows": 1,
                    "data": "mysql/schools.jsonl",
                    "schema": "mysql/schools.sql",
                }
            ]
        }

    def pocketbase_backup(temp_dir: Path):
        path = temp_dir / "pocketbase.zip"
        path.write_bytes(b"PK-pb-snapshot")
        return path, "pb.zip"

    monkeypatch.setattr(google_drive, "_dump_mysql", dump_mysql)
    monkeypatch.setattr(google_drive, "_pocketbase_backup", pocketbase_backup)
    encrypted = tmp_path / "full.kbackup"
    decrypted = tmp_path / "full.zip"
    google_drive._create_archive(encrypted)
    google_drive._decrypt_file(encrypted, decrypted)

    with zipfile.ZipFile(decrypted) as archive:
        manifest = google_drive._manifest(archive)
        assert manifest["database"]["tables"][0]["rows"] == 1
        assert archive.read("mysql/schools.jsonl") == b'["A"]\n'
        assert archive.read("pocketbase.zip") == b"PK-pb-snapshot"
        assert archive.read("files/data/licences.json") == b"{}"
        assert archive.read("files/releases/kontaa.apk") == b"release"


def test_pocketbase_backup_download_streams_valid_archive(tmp_path, monkeypatch):
    backup_name = ""
    expected_content = b"PK-pocketbase-snapshot"

    def handle(request: httpx.Request) -> httpx.Response:
        assert request.url.path == f"/api/backups/{backup_name}"
        assert request.url.params["token"] == "download-token"
        return httpx.Response(200, content=expected_content)

    class FakePocketBase:
        _http = httpx.Client(transport=httpx.MockTransport(handle))

        def _url(self, path: str) -> str:
            return f"http://pocketbase.test{path}"

        def _admin(self, method: str, path: str, **kwargs) -> httpx.Response:
            nonlocal backup_name
            if method == "POST" and path == "/api/backups":
                backup_name = kwargs["json"]["name"]
                return httpx.Response(200, json={})
            if method == "GET" and path == "/api/backups":
                return httpx.Response(200, json=[{"key": backup_name}])
            if method == "POST" and path == "/api/files/token":
                return httpx.Response(200, json={"token": "download-token"})
            raise AssertionError(f"Unexpected PocketBase call: {method} {path}")

        def _json(self, response: httpx.Response, _what: str):
            return response.json()

    client = FakePocketBase()
    monkeypatch.setattr(google_drive.pocketbase, "enabled", lambda: True)
    monkeypatch.setattr(google_drive.pocketbase, "client", lambda: client)

    path, name = google_drive._pocketbase_backup(tmp_path)
    assert name.startswith("kontaa_drive_")
    assert path.read_bytes() == expected_content
    client._http.close()


def test_manifest_checks_member_hashes_and_rejects_bad_entries(tmp_path):
    content = b"mysql table rows\n"
    manifest = {
        "format": google_drive.ARCHIVE_FORMAT,
        "version": google_drive.ARCHIVE_VERSION,
        "database": {
            "tables": [
                {"name": "schools", "columns": ["code"], "data": "mysql/schools.jsonl", "schema": "mysql/schools.sql"}
            ]
        },
        "files": {
            "mysql/schools.jsonl": hashlib.sha256(content).hexdigest(),
            "mysql/schools.sql": hashlib.sha256(b"create table").hexdigest(),
            "pocketbase.zip": hashlib.sha256(b"PK").hexdigest(),
        },
    }
    path = tmp_path / "archive.zip"
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("mysql/schools.jsonl", content)
        archive.writestr("mysql/schools.sql", b"create table")
        archive.writestr("pocketbase.zip", b"PK")
        archive.writestr("manifest.json", json.dumps(manifest))
    with zipfile.ZipFile(path) as archive:
        assert google_drive._manifest(archive)["version"] == 1

    manifest["files"]["mysql/schools.jsonl"] = "0" * 64
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("mysql/schools.jsonl", content)
        archive.writestr("mysql/schools.sql", b"create table")
        archive.writestr("pocketbase.zip", b"PK")
        archive.writestr("manifest.json", json.dumps(manifest))
    with zipfile.ZipFile(path) as archive:
        with pytest.raises(google_drive.DriveError, match="integrity"):
            google_drive._manifest(archive)


def test_safe_extract_refuses_path_traversal(tmp_path):
    path = tmp_path / "unsafe.zip"
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("../outside.txt", "nope")
    with zipfile.ZipFile(path) as archive:
        with pytest.raises(google_drive.DriveError, match="unsafe"):
            google_drive._safe_extract(archive, "../outside.txt", tmp_path / "dest")
    assert not (tmp_path / "outside.txt").exists()


def test_drive_admin_status_requires_admin_token(monkeypatch):
    from app.settings import settings as app_settings

    monkeypatch.setattr(app_settings, "licence_admin_token", "drive-admin-test-token")
    monkeypatch.setattr(
        google_drive,
        "status",
        lambda: {
            "configured": False,
            "connected": False,
            "pocketbaseConfigured": False,
            "autoBackup": False,
            "retentionDays": 30,
            "job": {},
        },
    )
    from app.main import app

    client = TestClient(app)
    assert client.get("/api/v1/admin/google-drive").status_code == 401
    response = client.get(
        "/api/v1/admin/google-drive",
        headers={"X-Admin-Token": "drive-admin-test-token"},
    )
    assert response.status_code == 200
    assert response.json()["connected"] is False
