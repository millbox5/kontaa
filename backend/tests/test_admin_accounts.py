from __future__ import annotations

from contextlib import contextmanager
from datetime import datetime, timezone

from app.api import admin_accounts


class _Cursor:
    def __init__(self) -> None:
        self.rows: list[dict] = []

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def execute(self, query, _params=None):
        if "FROM sync_devices" in query:
            self.rows = [
                {
                    "id": "device-1",
                    "school_code": "RW-001",
                    "install_id": "install-1",
                    "machine_id": "machine-1",
                    "device_label": "OFFICE-PC",
                    "app_version": "1.2.3",
                    "last_seen_at": "2026-10-28T12:00:00Z",
                    "last_pull_at": "2026-10-28T12:01:00Z",
                    "school_name": "GS Kigarama",
                }
            ]
        else:
            now = datetime.now(timezone.utc).isoformat()
            self.rows = [
                {
                    "id": "session-1",
                    "school_code": "RW-001",
                    "user_id": "user-1",
                    "install_id": "install-1",
                    "device_label": "OFFICE-PC",
                    "app_version": "1.2.3",
                    "started_at": now,
                    "last_seen_at": now,
                    "presence_at": now,
                    "revoked_at": "",
                    "full_name": "Test User",
                    "email": "user@example.com",
                    "role": "storekeeper",
                    "status": "active",
                    "is_active": 1,
                    "deactivated_at": None,
                    "school_name": "GS Kigarama",
                }
            ]

    def fetchall(self):
        return self.rows


class _Connection:
    def __init__(self, cursor: _Cursor):
        self._cursor = cursor

    def cursor(self):
        return self._cursor


def test_office_snapshot_reads_mysql_devices_and_sessions(monkeypatch):
    cursor = _Cursor()

    @contextmanager
    def connection():
        yield _Connection(cursor)

    monkeypatch.setattr(admin_accounts.db, "enabled", lambda: True)
    monkeypatch.setattr(admin_accounts.db, "connection", connection)

    result = admin_accounts.admin_office("admin@example.com")

    assert result["devices"] == [
        {
            "id": "device-1",
            "schoolCode": "RW-001",
            "schoolName": "GS Kigarama",
            "installId": "install-1",
            "machineId": "machine-1",
            "label": "OFFICE-PC",
            "appVersion": "1.2.3",
            "lastSeenAt": "2026-10-28T12:00:00Z",
            "lastPullAt": "2026-10-28T12:01:00Z",
        }
    ]
    [session] = result["sessions"]
    assert session["email"] == "user@example.com"
    assert session["schoolName"] == "GS Kigarama"
    assert session["userId"] == "user-1"
    assert session["installId"] == "install-1"
    assert session["role"] == "storekeeper"
    assert session["isActive"] is True
    assert session["active"] is True
    assert session["live"] is True
