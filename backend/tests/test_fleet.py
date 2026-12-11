"""IT rollout CLI: links, scripts, runs, snapshot upload and analysis.

Runs without MySQL: the cloud replay is switched off, so these check that a
snapshot is stored, read and reported, and that replay says why it skipped.
"""

from __future__ import annotations

import gzip
import json
import sqlite3
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.fleet import snapshot as snap
from app.fleet import store
from app.settings import settings

ADMIN = {"X-Admin-Token": "fleet-test-token", "X-Admin-Actor": "it@kontaa.test"}


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "fleet_dir", str(tmp_path / "fleet"))
    monkeypatch.setattr(settings, "releases_dir", str(tmp_path / "releases"))
    monkeypatch.setattr(settings, "licence_admin_token", ADMIN["X-Admin-Token"])
    monkeypatch.setattr(settings, "public_base_url", "https://api.kontaa.test")
    monkeypatch.setattr(snap.db, "enabled", lambda: False)
    (tmp_path / "releases").mkdir()
    import app.main as m

    return TestClient(m.app)


def kv(text: str) -> dict[str, str]:
    return dict(line.split("=", 1) for line in text.strip().splitlines() if "=" in line)


def make_db(path: Path, *, school_code: str = "GS-KIGALI", queued: int = 2) -> Path:
    conn = sqlite3.connect(path)
    conn.executescript(
        """
        CREATE TABLE school (id TEXT PRIMARY KEY, name TEXT, code TEXT);
        CREATE TABLE install (id INTEGER PRIMARY KEY, install_id TEXT, machine_id TEXT, created_at TEXT);
        CREATE TABLE items (id TEXT PRIMARY KEY);
        CREATE TABLE stock_movements (id TEXT PRIMARY KEY);
        CREATE TABLE sync_queue (
          id TEXT PRIMARY KEY, entity TEXT, entity_id TEXT, operation TEXT, payload TEXT,
          queued_at TEXT, state TEXT DEFAULT 'pending', attempts INTEGER DEFAULT 0,
          last_attempt_at TEXT, last_error TEXT, priority INTEGER DEFAULT 5
        );
        """
    )
    conn.execute("INSERT INTO school VALUES ('s1', 'GS Kigali', ?)", (school_code,))
    conn.execute("INSERT INTO install VALUES (1, 'inst-1', 'mach-1', '2026-01-01')")
    conn.executemany("INSERT INTO items VALUES (?)", [(f"i{n}",) for n in range(5)])
    for n in range(queued):
        conn.execute(
            "INSERT INTO sync_queue (id, entity, entity_id, operation, payload, queued_at, state) "
            "VALUES (?, 'items', ?, 'create', ?, '2026-01-01', ?)",
            (f"q{n}", f"i{n}", json.dumps({"id": f"i{n}", "name": "Chalk"}), "failed" if n == 0 else "pending"),
        )
    conn.commit()
    conn.close()
    return path


def new_link(client, **body) -> dict:
    r = client.post("/api/v1/admin/fleet/links", json=body, headers=ADMIN)
    assert r.status_code == 200, r.text
    return r.json()


def register(client, code: str, **fields) -> dict[str, str]:
    form = {"hostname": "LAB-PC-01", "os": "linux", "arch": "x86_64", "user": "it", "app_version": "1.6.0"}
    form.update(fields)
    r = client.post(f"/api/v1/fleet/{code}/runs", data=form)
    return kv(r.text)


def test_link_lifecycle_and_commands(client):
    link = new_link(client, label="Lab", schoolCode="GS-KIGALI", expiresDays=3)
    assert link["state"] == "active" and len(link["code"]) == store.CODE_LENGTH
    cmds = link["commands"]
    assert cmds["linux"] == f"curl -fsSL https://api.kontaa.test/k/{link['code']} | bash"
    assert f"https://api.kontaa.test/k/{link['code']}.ps1" in cmds["windows"]
    assert cmds["windows"].startswith("powershell -NoProfile -ExecutionPolicy Bypass")

    listing = client.get("/api/v1/admin/fleet", headers=ADMIN).json()
    assert [l["code"] for l in listing["links"]] == [link["code"]]

    revoked = client.post(f"/api/v1/admin/fleet/links/{link['code']}/revoke", headers=ADMIN).json()
    assert revoked["state"] == "revoked"
    reply = register(client, link["code"])
    assert reply["ok"] == "0" and "switched off" in reply["error"]


def test_admin_routes_need_token(client):
    assert client.get("/api/v1/admin/fleet").status_code == 401
    assert client.post("/api/v1/admin/fleet/links", json={}).status_code == 401


def test_link_must_do_something(client):
    r = client.post(
        "/api/v1/admin/fleet/links", json={"sync": False, "update": False}, headers=ADMIN
    )
    assert r.status_code == 400


def test_scripts_are_rendered_with_base_and_code(client):
    code = new_link(client)["code"]
    sh = client.get(f"/k/{code}")
    assert sh.status_code == 200
    assert 'KONTAA_BASE="https://api.kontaa.test"' in sh.text
    assert f'KONTAA_CODE="{code}"' in sh.text
    assert "__KONTAA_" not in sh.text
    assert sh.text.rstrip().endswith('main "$@"')

    ps = client.get(f"/k/{code}.ps1")
    assert ps.status_code == 200
    assert f"$script:Code = '{code}'" in ps.text
    assert "__KONTAA_" not in ps.text
    assert "\r\n" in ps.text
    ps.text.encode("ascii")  # PowerShell 2 reads it in the ANSI code page


def test_rollout_ensures_shortcuts_even_for_existing_installs(client):
    code = new_link(client)["code"]
    sh = client.get(f"/k/{code}").text
    ps = client.get(f"/k/{code}.ps1").text

    assert 'add_launcher "$INSTALL_DIR"' in sh
    assert 'write_launcher "$desktop/Kontaa.desktop"' in sh
    assert 'Add-Shortcuts $script:InstallDir' in ps
    assert "$lnk.IconLocation = Join-Path $dir 'rssms.exe'" in ps


def test_behind_a_tls_proxy_the_script_uses_https(client, monkeypatch):
    """Without PUBLIC_BASE_URL the app only sees the proxy's plain http. An
    http base made the script's first POST hit a 301 and stop with a blank
    error, so the forwarded scheme must win."""
    monkeypatch.setattr(settings, "public_base_url", "")
    proxied = {"x-forwarded-proto": "https", "x-forwarded-host": "api.kontaa.example"}
    r = client.post("/api/v1/admin/fleet/links", json={}, headers={**ADMIN, **proxied})
    link = r.json()
    assert link["commands"]["linux"].startswith("curl -fsSL https://api.kontaa.example/k/")
    sh = client.get(f"/k/{link['code']}", headers=proxied)
    assert 'KONTAA_BASE="https://api.kontaa.example"' in sh.text


def test_unknown_code_serves_a_readable_error(client):
    sh = client.get("/k/nosuchcode")
    assert "not valid" in sh.text and "exit 1" in sh.text
    ps = client.get("/k/nosuchcode.ps1")
    assert "Write-Host" in ps.text and "not valid" in ps.text


def test_register_offers_an_installable_update(client, tmp_path):
    (tmp_path / "releases" / "rssms-1.7.0-linux.tar.gz").write_bytes(b"build")
    code = new_link(client)["code"]
    reply = register(client, code, app_version="1.6.0")
    assert reply["ok"] == "1" and reply["run"] and reply["token"]
    assert reply["update_available"] == "1"
    assert reply["latest"] == "1.7.0" and reply["package"] == "tar.gz"
    assert reply["url"] == "https://api.kontaa.test/api/v1/app/download?file=rssms-1.7.0-linux.tar.gz"
    assert len(reply["sha256"]) == 64

    current = register(client, code, app_version="1.7.0")
    assert current["update_available"] == "0" and current["latest"] == "1.7.0"


def test_events_require_the_run_token_and_finish_the_run(client):
    code = new_link(client)["code"]
    reply = register(client, code)
    run, token = reply["run"], reply["token"]
    url = f"/api/v1/fleet/runs/{run}/events"

    assert kv(client.post(url, data={"message": "x"}).text)["ok"] == "0"
    assert kv(client.post(url, data={"message": "x"}, headers={"Authorization": "Bearer nope"}).text)["ok"] == "0"

    auth = {"Authorization": f"Bearer {token}"}
    ok = client.post(url, data={"level": "ok", "step": "backup", "message": "Saved", "progress": "35"}, headers=auth)
    assert kv(ok.text)["ok"] == "1"
    done = client.post(
        url,
        data={"level": "ok", "step": "done", "message": "Finished", "progress": "100",
              "status": "succeeded", "app_version_after": "1.7.0"},
        headers=auth,
    )
    assert kv(done.text)["ok"] == "1"

    detail = client.get(f"/api/v1/admin/fleet/runs/{run}", headers=ADMIN).json()
    assert detail["status"] == "succeeded" and detail["progress"] == 100
    assert detail["appVersionBefore"] == "1.6.0" and detail["appVersionAfter"] == "1.7.0"
    assert [e["message"] for e in detail["events"]][-2:] == ["Saved", "Finished"]
    # A finished run accepts nothing more.
    assert kv(client.post(url, data={"message": "late"}, headers=auth).text)["ok"] == "0"


def test_snapshot_upload_is_read_and_reported(client, tmp_path):
    code = new_link(client, schoolCode="GS-KIGALI")["code"]
    reply = register(client, code)
    run, auth = reply["run"], {"Authorization": f"Bearer {reply['token']}"}

    db_file = make_db(tmp_path / "rssms.db")
    r = client.put(
        f"/api/v1/fleet/runs/{run}/snapshot?name=rssms.db&part=db&user=amina",
        content=gzip.compress(db_file.read_bytes()),
        headers=auth,
    )
    out = kv(r.text)
    assert out["ok"] == "1", r.text
    assert out["school"] == "GS Kigali" and out["school_code"] == "GS-KIGALI"
    assert out["healthy"] == "1" and out["items"] == "5" and out["unsynced"] == "2"
    assert out["sync_state"] == "skipped" and "not configured" in out["message"]

    detail = client.get(f"/api/v1/admin/fleet/runs/{run}", headers=ADMIN).json()
    assert detail["snapshots"][0]["unsyncedByEntity"] == {"items": 2}
    assert detail["snapshots"][0]["stuck"] == 1
    stored = list((Path(settings.fleet_dir) / "snapshots" / run).iterdir())
    assert [p.name for p in stored] == ["amina--rssms.db"]


def test_snapshot_from_another_school_is_kept_but_not_replayed(client, tmp_path):
    code = new_link(client, schoolCode="GS-HUYE")["code"]
    reply = register(client, code)
    db_file = make_db(tmp_path / "rssms.db", school_code="GS-KIGALI")
    r = client.put(
        f"/api/v1/fleet/runs/{reply['run']}/snapshot?name=rssms.db",
        content=gzip.compress(db_file.read_bytes()),
        headers={"Authorization": f"Bearer {reply['token']}"},
    )
    out = kv(r.text)
    assert out["ok"] == "1" and out["sync_state"] == "skipped"
    assert "belongs to GS-KIGALI, not GS-HUYE" in out["message"]


def test_snapshot_rejects_non_kontaa_files(client, tmp_path):
    reply = register(client, new_link(client)["code"])
    auth = {"Authorization": f"Bearer {reply['token']}"}
    url = f"/api/v1/fleet/runs/{reply['run']}/snapshot?name=rssms.db"

    assert kv(client.put(url, content=gzip.compress(b"hello"), headers=auth).text)["ok"] == "0"
    assert kv(client.put(url, content=b"not gzip", headers=auth).text)["ok"] == "0"
    other = tmp_path / "other.db"
    sqlite3.connect(other).execute("CREATE TABLE t (x)").connection.commit()
    out = kv(client.put(url, content=gzip.compress(other.read_bytes()), headers=auth).text)
    assert out["ok"] == "0" and "not a Kontaa database" in out["error"]


def test_wal_is_folded_into_the_snapshot(tmp_path):
    path = make_db(tmp_path / "live.db", queued=0)
    writer = sqlite3.connect(path)
    writer.execute("PRAGMA journal_mode=WAL")
    writer.execute("PRAGMA wal_autocheckpoint=0")
    writer.execute(
        "INSERT INTO sync_queue (id, entity, entity_id, operation, payload, queued_at) "
        "VALUES ('w1', 'items', 'iw', 'update', '{\"id\": \"iw\"}', '2026-02-01')"
    )
    writer.commit()
    copy_db, copy_wal = tmp_path / "up.db", tmp_path / "up.db-wal"
    copy_db.write_bytes(path.read_bytes())
    copy_wal.write_bytes(Path(str(path) + "-wal").read_bytes())
    writer.close()

    without, _ = snap.read_snapshot(copy_db)
    with_wal, outbox = snap.read_snapshot(copy_db, copy_wal)
    assert without["unsynced"] == 0
    assert with_wal["unsynced"] == 1 and outbox[0]["id"] == "iw"


def test_replay_skips_without_school_or_with_empty_outbox():
    assert snap.replay_outbox("GS", [])["state"] == "done"
    assert snap.replay_outbox("", [{"entity": "items"}])["state"] == "skipped"
