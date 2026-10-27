from __future__ import annotations

from fastapi.testclient import TestClient

from app import db, system_reset
from app.api import system
from app.main import app
from app.settings import settings

TOKEN = "admin-test-token"
H = {"X-Admin-Token": TOKEN, "X-Admin-Actor": "tester"}


class FakeCursor:
    def __init__(self, tables: tuple[str, ...] | None = None) -> None:
        self.statements: list[str] = []
        self.tables = system_reset.TRUNCATABLE_TABLES if tables is None else tables
        self.rowcount = 0

    def __enter__(self) -> "FakeCursor":
        return self

    def __exit__(self, *_: object) -> bool:
        return False

    def execute(self, statement: str, _params: object = None) -> None:
        self.statements.append(statement)
        self.rowcount = 3

    def fetchall(self) -> list[dict[str, str]]:
        return [{"name": table} for table in self.tables]


class FakeConnection:
    def __init__(self, tables: tuple[str, ...] | None = None) -> None:
        self.cur = FakeCursor(tables)

    def cursor(self) -> FakeCursor:
        return self.cur


def test_truncate_tables_empties_every_operational_table():
    conn = FakeConnection()

    deleted = system_reset.truncate_tables(conn)

    assert list(deleted) == list(system_reset.TRUNCATABLE_TABLES)
    assert set(deleted.values()) == {3}
    deletes = [s for s in conn.cur.statements if s.startswith("DELETE FROM `")]
    assert len(deletes) == len(system_reset.TRUNCATABLE_TABLES)


def test_truncate_tables_skips_a_table_this_deployment_does_not_have():
    present = tuple(t for t in system_reset.TRUNCATABLE_TABLES if t != "sync_records_bak")
    conn = FakeConnection(present)

    deleted = system_reset.truncate_tables(conn)

    assert "sync_records_bak" not in deleted
    assert "sync_records" in deleted


def test_plans_are_not_cleared():
    assert "plans" not in system_reset.TRUNCATABLE_TABLES


def test_route_requires_the_admin_token(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    client = TestClient(app)

    response = client.post(
        "/api/v1/admin/system/truncate",
        json={"confirm": system.CONFIRMATION},
    )

    assert response.status_code == 401


def test_route_requires_the_confirmation_phrase(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    client = TestClient(app)

    response = client.post(
        "/api/v1/admin/system/truncate",
        json={"confirm": "yes"},
        headers=H,
    )

    assert response.status_code == 400
    assert system.CONFIRMATION in response.json()["detail"]


def test_route_truncates_when_confirmed(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    monkeypatch.setattr(db, "enabled", lambda: True)
    called: dict[str, bool] = {}

    def fake_truncate() -> dict[str, int]:
        called["done"] = True
        return {"schools": 4}

    monkeypatch.setattr(system_reset, "truncate_system", fake_truncate)
    client = TestClient(app)

    response = client.post(
        "/api/v1/admin/system/truncate",
        json={"confirm": system.CONFIRMATION, "note": "clearing test data"},
        headers=H,
    )

    assert response.status_code == 200, response.text
    assert response.json() == {"ok": True, "deleted": {"schools": 4}}
    assert called == {"done": True}


def test_route_refuses_without_a_database(monkeypatch):
    monkeypatch.setattr(settings, "licence_admin_token", TOKEN)
    monkeypatch.setattr(db, "enabled", lambda: False)
    client = TestClient(app)

    response = client.post(
        "/api/v1/admin/system/truncate",
        json={"confirm": system.CONFIRMATION},
        headers=H,
    )

    assert response.status_code == 503
