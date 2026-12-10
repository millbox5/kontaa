from __future__ import annotations

import json
from contextlib import contextmanager

from app.api import admin_records


class _Cursor:
    def __init__(self, queries: list[tuple[str, tuple | None]]):
        self.queries = queries
        self.rows: list[dict] = []
        self.row: dict = {}

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def execute(self, query, params=None):
        self.queries.append((query, params))
        if "information_schema.columns" in query:
            self.rows = [
                {"name": name}
                for name in (
                    "record_id",
                    "school_code",
                    "full_name",
                    "email",
                    "status",
                    "updated_at",
                    "deleted_at",
                    "password_hash",
                    "password_salt",
                    "signature",
                )
            ]
        elif "COUNT(*) AS total" in query:
            self.row = {"total": 1}
        elif "FROM `users`" in query and "SELECT *" not in query:
            self.rows = [
                {
                    "record_id": "user-1",
                    "school_code": "SCH-1",
                    "full_name": "Ada User",
                    "email": "ada@example.com",
                    "status": "active",
                    "updated_at": "2026-01-01",
                    "deleted_at": None,
                }
            ]
        elif "FROM schools" in query:
            self.row = {"code": "SCH-1", "name": "School One", "created_at": "2025-01-01"}
        elif "FROM sync_records" in query:
            self.row = {
                "payload": json.dumps(
                    {
                        "code": "SCH-1",
                        "name": "School One",
                        "phone": "123",
                        "password_hash": "never-export",
                    }
                )
            }
        elif "FROM `users`" in query and "SELECT *" in query:
            self.rows = [{"record_id": "user-1", "school_code": "SCH-1"}]
        else:
            self.rows = []

    def fetchall(self):
        return self.rows

    def fetchone(self):
        return self.row


class _Connection:
    def __init__(self, queries: list[tuple[str, tuple | None]]):
        self.queries = queries

    def cursor(self):
        return _Cursor(self.queries)


def test_admin_records_are_read_only_and_exclude_sensitive_columns(monkeypatch):
    queries: list[tuple[str, tuple | None]] = []

    @contextmanager
    def connection():
        yield _Connection(queries)

    monkeypatch.setattr(admin_records.db, "enabled", lambda: True)
    monkeypatch.setattr(admin_records.db, "connection", connection)

    result = admin_records.list_admin_records(
        entity="users",
        school="SCH-1",
        q="Ada",
        page=2,
        limit=50,
        _actor="admin@example.com",
    )

    assert result["total"] == 1
    assert result["records"][0]["label"] == "Ada User"
    assert result["records"][0]["schoolCode"] == "SCH-1"
    assert "password_hash" not in result["records"][0]["fields"]
    assert "password_salt" not in result["records"][0]["fields"]
    select_query, select_params = next(
        (query, params)
        for query, params in queries
        if "FROM `users`" in query and "SELECT COUNT(*)" not in query
    )
    assert "password_hash" not in select_query
    assert "signature" not in select_query
    assert select_params[-2:] == (50, 50)


def test_school_export_omits_signatures_and_unapproved_profile_fields(monkeypatch):
    queries: list[tuple[str, tuple | None]] = []

    @contextmanager
    def transaction():
        yield _Connection(queries)

    monkeypatch.setattr(admin_records.db, "enabled", lambda: True)
    monkeypatch.setattr(admin_records.db, "transaction", transaction)
    monkeypatch.setattr(admin_records.sync_engine, "SYNC_ENTITIES", ("users",))
    monkeypatch.setattr(admin_records.sync_engine, "_pk", lambda _entity: "record_id")
    monkeypatch.setattr(
        admin_records.sync_engine,
        "PULLERS",
        {"users": lambda *_args: {"id": "user-1", "email": "ada@example.com", "signature": "private"}},
    )

    result = admin_records.export_school("SCH-1", _actor="admin@example.com")

    assert result["school"]["profile"] == {
        "code": "SCH-1",
        "name": "School One",
        "phone": "123",
    }
    assert result["records"]["users"] == [{"id": "user-1", "email": "ada@example.com"}]
