"""The app must not demand CREATE DATABASE on a database that already exists.

Managed MySQL creates the database and grants the app user rights on it alone,
so an unconditional ``CREATE DATABASE`` fails there even though the schema is
ready.
"""

from __future__ import annotations

from contextlib import contextmanager

import pymysql
import pytest

from app import db


class _Cursor:
    def __init__(self, statements: list[str]):
        self.statements = statements

    def __enter__(self):
        return self

    def __exit__(self, *_: object) -> bool:
        return False

    def execute(self, sql: str) -> None:
        self.statements.append(sql)


class _Connection:
    def __init__(self, statements: list[str]):
        self.statements = statements

    def cursor(self) -> _Cursor:
        return _Cursor(self.statements)


def _patch_connections(
    monkeypatch: pytest.MonkeyPatch, calls: list[bool], statements: list[str],
    *, fail_with: int | None = None,
) -> None:
    @contextmanager
    def fake_connection(*, with_database: bool = True):
        calls.append(with_database)
        if with_database and fail_with is not None:
            raise pymysql.err.OperationalError(fail_with, "from test")
        yield _Connection(statements)

    monkeypatch.setattr(db, "connection", fake_connection)


def test_existing_database_needs_no_create_database(monkeypatch) -> None:
    calls: list[bool] = []
    statements: list[str] = []
    _patch_connections(monkeypatch, calls, statements)

    db._create_database_if_missing()

    assert calls == [True]
    assert statements == []


def test_unknown_database_is_created(monkeypatch) -> None:
    calls: list[bool] = []
    statements: list[str] = []
    _patch_connections(monkeypatch, calls, statements, fail_with=1049)

    db._create_database_if_missing()

    assert calls == [True, False]
    assert statements and "CREATE DATABASE IF NOT EXISTS" in statements[0]


def test_access_denied_is_not_treated_as_missing(monkeypatch) -> None:
    calls: list[bool] = []
    statements: list[str] = []
    _patch_connections(monkeypatch, calls, statements, fail_with=1044)

    with pytest.raises(pymysql.err.OperationalError):
        db._create_database_if_missing()

    assert calls == [True]
