from __future__ import annotations

from contextlib import contextmanager

from fastapi.testclient import TestClient

from app.api import admin_auth
from app.api import _admin as admin_guard
from app.api.licence import _admin as licence_admin
from app.main import app
from app.services import email_sender
from app.settings import settings


class _Cursor:
    def __init__(self, *, row=None):
        self.row = row
        self.rowcount = 1
        self.calls: list[tuple[str, tuple | None]] = []

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def execute(self, query, params=None):
        self.calls.append((query, params))

    def fetchone(self):
        return self.row


class _Connection:
    def __init__(self, cursor):
        self._cursor = cursor

    def cursor(self):
        return self._cursor


def test_admin_login_requires_password_then_starts_email_second_factor(monkeypatch):
    row = {
        "id": "owner-id",
        "email": settings.admin_owner_email,
        "full_name": "Kontaa owner",
        "password_hash": "encoded",
        "password_salt": "salt",
        "is_active": 1,
    }
    cursor = _Cursor(row=row)

    @contextmanager
    def connection():
        yield _Connection(cursor)

    monkeypatch.setattr(admin_auth.db, "enabled", lambda: True)
    monkeypatch.setattr(admin_auth.db, "connection", connection)
    monkeypatch.setattr(admin_auth.passwords, "verify_password", lambda *_args: True)
    monkeypatch.setattr(admin_auth, "_login_status", lambda *_args: None)
    monkeypatch.setattr(admin_auth, "_record_login_failure", lambda *_args, **_kwargs: None)
    monkeypatch.setattr(
        admin_auth,
        "_issue_challenge",
        lambda **kwargs: {
            "challengeId": "challenge",
            "delivery": "email",
            "for": kwargs["purpose"],
        },
    )

    response = TestClient(app).post(
        "/api/v1/admin/auth/login",
        json={"email": settings.admin_owner_email, "password": "correct-password"},
    )

    assert response.status_code == 200
    assert response.json()["requiresSecondFactor"] is True
    assert response.json()["for"] == "admin_login"


def test_bootstrap_owner_has_no_preassigned_password(monkeypatch):
    class BootstrapCursor(_Cursor):
        def fetchone(self):
            return None

    cursor = BootstrapCursor()

    @contextmanager
    def transaction():
        yield _Connection(cursor)

    monkeypatch.setattr(admin_auth.db, "transaction", transaction)
    monkeypatch.setattr(settings, "admin_owner_email", "tuyishimireemmanuel24@gmail.com")

    admin_auth.ensure_bootstrap_owner()

    inserts = [call for call in cursor.calls if "INSERT INTO admin_users" in call[0]]
    assert len(inserts) == 1
    query, values = inserts[0]
    assert values[1] == "tuyishimireemmanuel24@gmail.com"
    assert "password_hash, password_salt, permissions" in query
    assert "NULL, NULL" in query


def test_admin_invite_email_contains_a_safe_acceptance_link():
    url = "https://panel.kontaa.kaascan.com/accept-invite?challenge=challenge-id"
    _, html, text = email_sender.render_code_email(
        purpose="admin_invite",
        code="123456",
        minutes=5,
        action_url=url,
    )

    assert f'href="{url}"' in html
    assert url in text
    assert "123456" in text


def test_admin_apis_accept_the_session_token_without_legacy_shared_secret(monkeypatch):
    principal = admin_auth.AdminPrincipal(
        id="admin-id",
        email="operator@example.com",
        full_name="Operator",
        permissions=("overview.view",),
        is_owner=False,
    )
    monkeypatch.setattr(admin_auth, "require_admin", lambda authorization: principal)

    assert admin_guard.admin_actor(authorization="Bearer session-token") == principal.email
    assert licence_admin(authorization="Bearer session-token") == principal.email


def test_licence_admin_route_uses_the_admin_session_header(monkeypatch):
    from types import SimpleNamespace

    principal = admin_auth.AdminPrincipal(
        id="admin-id",
        email="operator@example.com",
        full_name="Operator",
        permissions=("licences.manage",),
        is_owner=False,
    )
    monkeypatch.setattr(admin_auth, "require_admin", lambda _authorization: principal)
    monkeypatch.setattr(
        "app.api.licence._service",
        lambda: SimpleNamespace(list_licences=lambda limit: []),
    )

    response = TestClient(app).get(
        "/api/v1/admin/licences",
        headers={"Authorization": "Bearer session-token"},
    )

    assert response.status_code == 200
    assert response.json() == {"licences": []}
