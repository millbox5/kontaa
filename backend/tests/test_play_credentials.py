from __future__ import annotations

import base64
import json

import httpx
import pytest
from fastapi.testclient import TestClient
from nacl.bindings import crypto_box_seal_open
from nacl.public import PrivateKey

from app import play_admin, play_credentials
from app.main import app
from app.settings import settings

TOKEN = "admin-test-token"
H = {"X-Admin-Token": TOKEN}

GOOD_ACCOUNT = {
    "type": "service_account",
    "client_email": "play@kontaa.iam.gserviceaccount.com",
    "private_key": "-----BEGIN PRIVATE KEY-----\nMIIBVg\n-----END PRIVATE KEY-----\n",
    "project_id": "kontaa-play",
}


@pytest.fixture
def keypair():
    secret = PrivateKey.generate()
    return secret, base64.b64encode(secret.public_key.encode()).decode("ascii")


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    monkeypatch.setattr(settings, "github_releases_repo", "acme/kontaa")
    monkeypatch.setattr(settings, "github_token", "ghp_test")
    return TestClient(app)


def make_transport(monkeypatch, key_b64: str, put_status: int = 201):
    """Answers the three GitHub endpoints the module touches; records the PUTs."""
    puts: list[tuple[str, dict]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        if path == "/repos/acme/kontaa/actions/secrets/public-key":
            return httpx.Response(200, json={"key_id": "key-1", "key": key_b64})
        if path == "/repos/acme/kontaa/actions/secrets":
            return httpx.Response(
                200,
                json={
                    "total_count": 1,
                    "secrets": [
                        {"name": "ANDROID_KEY_ALIAS", "created_at": "2026-01-01T00:00:00Z",
                         "updated_at": "2026-09-30T08:00:00Z"}
                    ],
                },
            )
        if request.method == "PUT" and path.startswith("/repos/acme/kontaa/actions/secrets/"):
            puts.append((path.rsplit("/", 1)[-1], json.loads(request.content)))
            return httpx.Response(put_status)
        raise AssertionError(f"unexpected GitHub call {request.method} {path}")

    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(handler))
    return puts


def decrypt(secret: PrivateKey, payload: dict) -> bytes:
    assert payload["key_id"] == "key-1"
    sealed = base64.b64decode(payload["encrypted_value"])
    return crypto_box_seal_open(sealed, secret.public_key.encode(), secret.encode())


def test_status_reports_presence_never_values(client, keypair, monkeypatch):
    _secret, key_b64 = keypair
    make_transport(monkeypatch, key_b64)
    r = client.get("/api/v1/admin/play/credentials", headers=H)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["repo"] == "acme/kontaa"
    by_field = {c["field"]: c for c in body["credentials"]}
    assert set(by_field) == {
        "service_account_json", "oauth_credentials_json", "keystore_base64",
        "keystore_password", "key_alias", "key_password",
    }
    assert by_field["key_alias"]["present"] is True
    assert by_field["key_alias"]["updatedAt"] == "2026-09-30T08:00:00Z"
    assert by_field["keystore_base64"]["present"] is False
    # The only key-shaped thing in the payload is the secret's own name.
    assert GOOD_ACCOUNT["private_key"] not in r.text
    assert GOOD_ACCOUNT["client_email"] not in r.text


def test_save_encrypts_each_field_and_answers_with_status(client, keypair, monkeypatch):
    secret, key_b64 = keypair
    puts = make_transport(monkeypatch, key_b64)
    keystore = base64.b64encode(b"k" * 512).decode()
    body = {
        "service_account_json": json.dumps(GOOD_ACCOUNT),
        "keystore_base64": keystore,
        "keystore_password": "Tr0ub4dor-and-rotation",
        "key_alias": "kontaa",
        "key_password": "key pass",
    }
    r = client.put("/api/v1/admin/play/credentials", json=body, headers=H)
    assert r.status_code == 200, r.text
    fields = [p[0] for p in puts]
    assert fields == [
        "GOOGLE_PLAY_SERVICE_ACCOUNT_JSON",
        "ANDROID_KEYSTORE_BASE64",
        "ANDROID_KEYSTORE_PASSWORD",
        "ANDROID_KEY_ALIAS",
        "ANDROID_KEY_PASSWORD",
    ]
    account = json.loads(decrypt(secret, puts[0][1]))
    assert account["client_email"] == GOOD_ACCOUNT["client_email"]
    assert decrypt(secret, puts[1][1]).decode() == keystore
    assert decrypt(secret, puts[3][1]).decode() == "kontaa"
    # The reply is the status shape, not an echo of anything submitted.
    assert "Tr0ub4dor" not in r.text
    assert {c["secret"] for c in r.json()["credentials"]} == set(play_credentials.SECRET_NAMES)


def test_oauth_credentials_are_validated_and_encrypted(client, keypair, monkeypatch):
    secret, key_b64 = keypair
    puts = make_transport(monkeypatch, key_b64)
    oauth = {
        "client_id": "oauth-client-id",
        "client_secret": "oauth-client-secret",
        "refresh_token": "oauth-refresh-token",
    }

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"oauth_credentials_json": json.dumps(oauth)},
        headers=H,
    )
    assert r.status_code == 400  # OAuth tokens are only accepted from the Google callback.
    assert puts == []

    # The callback uses the same validated secret writer directly.
    import asyncio

    asyncio.run(play_credentials.save_credentials({"oauth_credentials_json": json.dumps(oauth)}))
    assert [name for name, _ in puts] == ["GOOGLE_PLAY_OAUTH_JSON"]
    assert json.loads(decrypt(secret, puts[0][1])) == oauth


def test_only_the_fields_you_send_are_written(client, keypair, monkeypatch):
    _secret, key_b64 = keypair
    puts = make_transport(monkeypatch, key_b64)
    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"key_password": "rotated", "service_account_json": "   "},
        headers=H,
    )
    assert r.status_code == 200, r.text
    assert [p[0] for p in puts] == ["ANDROID_KEY_PASSWORD"]


def test_validation_happens_before_github_is_touched(client, keypair, monkeypatch):
    _secret, key_b64 = keypair
    puts = make_transport(monkeypatch, key_b64)

    def assert_untouched(request: httpx.Request) -> httpx.Response:  # pragma: no cover
        raise AssertionError("GitHub should not be called")

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"service_account_json": "not json at all"},
        headers=H,
    )
    assert r.status_code == 400
    assert "not valid JSON" in r.json()["detail"]

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"service_account_json": json.dumps({"client_email": "a@b.c"})},
        headers=H,
    )
    assert r.status_code == 400
    assert "private_key" in r.json()["detail"]

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"oauth_credentials_json": json.dumps({"client_id": "id"})},
        headers=H,
    )
    assert r.status_code == 400
    assert "Nothing to save" in r.json()["detail"]

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"keystore_base64": "this is not base64 !!!"},
        headers=H,
    )
    assert r.status_code == 400
    assert "base64" in r.json()["detail"]

    r = client.put(
        "/api/v1/admin/play/credentials",
        json={"keystore_base64": base64.b64encode(b"x" * 10).decode()},
        headers=H,
    )
    assert r.status_code == 400
    assert "truncated" in r.json()["detail"]

    r = client.put("/api/v1/admin/play/credentials", json={}, headers=H)
    assert r.status_code == 400
    assert "Nothing to save" in r.json()["detail"]

    assert puts == []
    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(assert_untouched))


def test_a_refusal_to_write_explains_the_permission(client, keypair, monkeypatch):
    _secret, key_b64 = keypair
    make_transport(monkeypatch, key_b64)

    def forbidden(request: httpx.Request) -> httpx.Response:
        if request.method == "PUT":
            return httpx.Response(403, json={"message": "Resource not accessible by integration"})
        return httpx.Response(200, json={"key_id": "key-1", "key": key_b64})

    monkeypatch.setattr(play_admin, "github_transport", httpx.MockTransport(forbidden))
    r = client.put(
        "/api/v1/admin/play/credentials", json={"key_alias": "kontaa"}, headers=H
    )
    assert r.status_code == 502
    assert "Secrets: write" in r.json()["detail"]


def test_credentials_endpoints_need_the_admin_token(client):
    assert client.get("/api/v1/admin/play/credentials").status_code == 401
    assert client.put("/api/v1/admin/play/credentials", json={}).status_code == 401


def test_missing_setup_answers_503(client, monkeypatch):
    monkeypatch.setattr(settings, "github_releases_repo", "")
    r = client.put("/api/v1/admin/play/credentials", json={"key_alias": "a"}, headers=H)
    assert r.status_code == 503
    assert "GITHUB_RELEASES_REPO" in r.json()["detail"]

    monkeypatch.setattr(settings, "github_releases_repo", "acme/kontaa")
    monkeypatch.setattr(settings, "github_token", "")
    r = client.get("/api/v1/admin/play/credentials", headers=H)
    # status() reads the repo config lazily through _secrets_url, which demands it.
    assert r.status_code == 503


def test_module_names_match_the_workflow(client):
    names = {secret for _f, secret, _l in play_credentials.CREDENTIAL_FIELDS}
    assert "GOOGLE_PLAY_SERVICE_ACCOUNT_JSON" in names
    assert "GOOGLE_PLAY_OAUTH_JSON" in names
    assert "ANDROID_KEYSTORE_BASE64" in names
