"""IT rollout CLI: the pasted one-liner, the machine's reports, the panel's view.

Public (what a school computer calls):

    GET  /k/<code>          the Linux/macOS script   (curl -fsSL … | bash)
    GET  /k/<code>.ps1      the Windows script       (PowerShell 2.0 and later)
    POST /api/v1/fleet/<code>/runs              register this machine
    POST /api/v1/fleet/runs/<id>/events         one step of progress
    PUT  /api/v1/fleet/runs/<id>/snapshot       a gzip'd local database

The machine-facing routes answer ``text/plain`` ``key=value`` lines, because
neither bash nor PowerShell 2 (Windows 7) can parse JSON without extra tools.

Admin (X-Admin-Token, used by the panel's IT rollout page):

    GET  /api/v1/admin/fleet                    links + recent runs
    POST /api/v1/admin/fleet/links              create a link
    POST /api/v1/admin/fleet/links/<code>/revoke
    GET  /api/v1/admin/fleet/runs/<id>          one run with its event log
"""

from __future__ import annotations

import gzip
import re
import shutil
import tempfile
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, quote

from fastapi import APIRouter, Header, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel

from app.api.licence import _admin
from app.fleet import snapshot as snap
from app.fleet import store
from app.payments.config import request_base
from app.settings import settings
from app.updates import is_newer, latest_for

router = APIRouter(tags=["fleet"])

SCRIPT_VERSION = "1"
_SCRIPTS = Path(__file__).resolve().parents[1] / "fleet" / "scripts"
_SAFE_BASE = re.compile(r"^https?://[A-Za-z0-9.\-]+(:\d{1,5})?(/[A-Za-z0-9._~\-/]*)?$")
_SAFE_PART = re.compile(r"[^A-Za-z0-9._-]+")
#: Uncompressed size a snapshot may expand to (guards against gzip bombs).
_MAX_EXPANDED = 4 * 1024 * 1024 * 1024
#: Package types each script knows how to install.
_INSTALLABLE = {"windows": ("zip",), "linux": ("tar.gz",)}


# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #


def public_base(request: Request) -> str:
    """The address machines reach this server on, safe to paste into a script."""
    configured = (settings.public_base_url or "").strip().rstrip("/")
    # Behind the platform's TLS proxy the app itself sees plain http; baking
    # that into the script made its first POST hit a 301 and die silently.
    base = configured or request_base(request) or str(request.base_url).rstrip("/")
    if not _SAFE_BASE.match(base):
        raise HTTPException(status_code=500, detail="PUBLIC_BASE_URL is not a plain http(s) address.")
    return base


def commands(base: str, code: str) -> dict[str, str]:
    ps1 = f"{base}/k/{code}.ps1"
    sh = f"{base}/k/{code}"
    return {
        # Works pasted into cmd.exe, PowerShell or Windows Terminal, Windows 7+.
        "windows": (
            'powershell -NoProfile -ExecutionPolicy Bypass -Command "'
            "[Net.ServicePointManager]::SecurityProtocol=3072;"
            f"iex ((New-Object Net.WebClient).DownloadString('{ps1}'))\""
        ),
        "linux": f"curl -fsSL {sh} | bash",
        "linuxAllUsers": f"curl -fsSL {sh} | sudo bash",
        "linuxWget": f"wget -qO- {sh} | bash",
    }


def _package_of(filename: str) -> str:
    lower = filename.lower()
    return "tar.gz" if lower.endswith(".tar.gz") else lower.rsplit(".", 1)[-1]


def _kv(values: dict[str, Any], status_code: int = 200) -> PlainTextResponse:
    lines = []
    for key, value in values.items():
        if isinstance(value, bool):
            value = "1" if value else "0"
        text = "" if value is None else str(value)
        lines.append(f"{key}={text.replace(chr(10), ' ').replace(chr(13), ' ')}")
    return PlainTextResponse("\n".join(lines) + "\n", status_code=status_code)


def _kv_error(exc: store.FleetError) -> PlainTextResponse:
    return _kv({"ok": False, "error": exc.message}, exc.status_code)


def _bearer(authorization: str | None) -> str:
    if not authorization:
        return ""
    parts = authorization.split()
    return parts[1] if len(parts) == 2 and parts[0].lower() == "bearer" else ""


async def _form(request: Request) -> dict[str, str]:
    body = (await request.body())[:64 * 1024].decode("utf-8", errors="replace")
    return {key: values[-1] for key, values in parse_qs(body, keep_blank_values=True).items()}


def _flag(value: str | None) -> bool:
    return str(value or "").strip().lower() in ("1", "true", "yes", "y")


def _client_ip(request: Request) -> str:
    return request.client.host if request.client else ""


def _error_script(kind: str, message: str) -> PlainTextResponse:
    safe = message.replace("'", "").replace('"', "").replace("`", "").replace("$", "")
    if kind == "ps1":
        body = f"Write-Host ''; Write-Host '  Kontaa: {safe}' -ForegroundColor Red; Write-Host ''\n"
    else:
        body = f"#!/usr/bin/env bash\nprintf '\\n  \\033[31mKontaa: %s\\033[0m\\n\\n' '{safe}' >&2\nexit 1\n"
    return PlainTextResponse(body, media_type="text/plain; charset=utf-8")


# --------------------------------------------------------------------------- #
# Scripts
# --------------------------------------------------------------------------- #


@router.get("/k/{name}", include_in_schema=False)
def rollout_script(name: str, request: Request) -> PlainTextResponse:
    kind = "sh"
    code = name
    for suffix, k in ((".ps1", "ps1"), (".sh", "sh")):
        if name.lower().endswith(suffix):
            code, kind = name[: -len(suffix)], k
    try:
        store.usable_link(code.lower())
    except store.FleetError as exc:
        return _error_script(kind, exc.message)
    template = (_SCRIPTS / ("kontaa.ps1" if kind == "ps1" else "kontaa.sh")).read_text("utf-8")
    body = (
        template.replace("__KONTAA_BASE__", public_base(request))
        .replace("__KONTAA_CODE__", code.lower())
        .replace("__KONTAA_SCRIPT_VERSION__", SCRIPT_VERSION)
    )
    if kind == "ps1":
        # Windows PowerShell keeps CRLF scripts happiest.
        body = body.replace("\r\n", "\n").replace("\n", "\r\n")
    return PlainTextResponse(
        body,
        media_type="text/plain; charset=utf-8",
        headers={"Cache-Control": "no-store"},
    )


# --------------------------------------------------------------------------- #
# Machine-facing API
# --------------------------------------------------------------------------- #


@router.post("/api/v1/fleet/{code}/runs", include_in_schema=False)
async def register_run(code: str, request: Request) -> PlainTextResponse:
    try:
        link = store.usable_link(code.lower())
    except store.FleetError as exc:
        return _kv_error(exc)
    form = await _form(request)
    platform = (form.get("os") or "").strip().lower()
    current = (form.get("app_version") or "").strip()

    release = latest_for(platform) if platform in _INSTALLABLE else None
    update: dict[str, Any] = {"update_available": False, "latest": "", "url": "", "sha256": "", "size": 0, "package": ""}
    if release is not None:
        update["latest"] = release.version
        package = _package_of(release.filename)
        installable = package in _INSTALLABLE[platform]
        if installable and (not current or is_newer(release.version, current)):
            update.update(
                update_available=True,
                url=f"{public_base(request)}/api/v1/app/download?file={quote(release.filename)}",
                sha256=release.sha256(),
                size=release.size,
                package=package,
            )

    store.prune_snapshots()
    run, token = store.start_run(
        link,
        {
            "hostname": form.get("hostname"),
            "os": platform,
            "os_version": form.get("os_version"),
            "arch": form.get("arch"),
            "username": form.get("user"),
            "script_version": form.get("script_version"),
            "install_dir": form.get("install_dir"),
            "app_version_before": current,
            "latest_version": update["latest"],
        },
        ip=_client_ip(request),
        is_admin=_flag(form.get("admin")),
    )
    return _kv(
        {
            "ok": True,
            "run": run["id"],
            "token": token,
            "school": link["schoolCode"],
            "label": link["label"],
            "sync": link["sync"],
            "update": link["update"],
            "relaunch": link["relaunch"],
            "panel": f"{public_base(request)}",
            **update,
        }
    )


@router.post("/api/v1/fleet/runs/{run_id}/events", include_in_schema=False)
async def run_event(
    run_id: str,
    request: Request,
    authorization: str | None = Header(default=None),
) -> PlainTextResponse:
    try:
        store.authorised_run(run_id, _bearer(authorization))
        form = await _form(request)
        progress = form.get("progress")
        store.record_event(
            run_id,
            level=form.get("level") or "info",
            step=form.get("step") or "",
            message=form.get("message") or "",
            progress=int(progress) if progress and progress.isdigit() else None,
            status=form.get("status") or None,
            install_dir=form.get("install_dir") or None,
            app_version_after=form.get("app_version_after") or None,
        )
    except store.FleetError as exc:
        return _kv_error(exc)
    return _kv({"ok": True})


def _store_upload(temp: Path, final: Path) -> None:
    """Gunzip [temp] into [final], refusing anything that expands absurdly."""
    written = 0
    with gzip.open(temp, "rb") as source, final.open("wb") as out:
        while True:
            chunk = source.read(1024 * 1024)
            if not chunk:
                break
            written += len(chunk)
            if written > _MAX_EXPANDED:
                raise store.FleetError(413, "The database is larger than the server accepts.")
            out.write(chunk)


def _process_snapshot(run: dict, folder: Path, key: str, name: str, user: str) -> dict[str, Any]:
    db_path = folder / f"{key}.db"
    wal_path = folder / f"{key}.db-wal"
    try:
        summary, outbox = snap.read_snapshot(db_path, wal_path if wal_path.exists() else None)
    except snap.SnapshotError as exc:
        return {"file": name, "user": user, "ok": False, "error": str(exc)}

    link_school = run["schoolCode"]
    school = summary["schoolCode"]
    if link_school and school and school.lower() != link_school.lower():
        replay = {
            "state": "skipped",
            "accepted": 0,
            "rejected": 0,
            "skipped": len(outbox),
            "reasons": [],
            "message": f"This database belongs to {school}, not {link_school}; it was kept but not synced.",
        }
    else:
        replay = snap.replay_outbox(school, outbox)
    return {"file": name, "user": user, "ok": True, **summary, "replay": replay}


@router.put("/api/v1/fleet/runs/{run_id}/snapshot", include_in_schema=False)
async def upload_snapshot(
    run_id: str,
    request: Request,
    name: str = Query(default="rssms.db"),
    part: str = Query(default="db"),
    user: str = Query(default=""),
    authorization: str | None = Header(default=None),
) -> PlainTextResponse:
    try:
        run = store.authorised_run(run_id, _bearer(authorization))
    except store.FleetError as exc:
        return _kv_error(exc)
    if part not in ("db", "wal"):
        return _kv({"ok": False, "error": "Unknown part."}, 400)

    safe_user = _SAFE_PART.sub("_", user)[:40] or "user"
    safe_name = _SAFE_PART.sub("_", name)[:80] or "rssms.db"
    if safe_name.endswith(".db"):
        safe_name = safe_name[:-3]
    key = f"{safe_user}--{safe_name}"
    folder = store.snapshots_dir(run_id)

    limit = settings.fleet_snapshot_max_bytes
    received = 0
    fd, temp_name = tempfile.mkstemp(prefix="upload-", suffix=".gz", dir=folder)
    temp = Path(temp_name)
    try:
        with open(fd, "wb") as out:
            async for chunk in request.stream():
                received += len(chunk)
                if received > limit:
                    return _kv({"ok": False, "error": "The database is larger than the server accepts."}, 413)
                out.write(chunk)
        final = folder / (f"{key}.db" if part == "db" else f"{key}.db-wal")
        try:
            await run_in_threadpool(_store_upload, temp, final)
        except store.FleetError as exc:
            return _kv_error(exc)
        except (OSError, EOFError, gzip.BadGzipFile) as exc:
            return _kv({"ok": False, "error": f"The upload was damaged: {exc}"}, 400)
    finally:
        temp.unlink(missing_ok=True)

    if part == "wal":
        return _kv({"ok": True, "stored": "wal"})

    result = await run_in_threadpool(_process_snapshot, run, folder, key, name, user)
    store.add_snapshot(run_id, result)
    if not result["ok"]:
        store.record_event(run_id, level="warn", step="sync", message=f"{name} ({user}): {result['error']}")
        return _kv({"ok": False, "error": result["error"]})

    replay = result["replay"]
    level = "ok" if replay["state"] == "done" and not replay["rejected"] else "warn"
    store.record_event(
        run_id,
        level=level,
        step="sync",
        message=(
            f"{result['schoolName'] or 'Unnamed school'} ({result['schoolCode'] or 'no code'}) "
            f"from {user}: {result['unsynced']} unsynced, {replay['message']}"
        ),
        school_code=result["schoolCode"] or None,
    )
    for reason in replay["reasons"][:5]:
        store.record_event(run_id, level="warn", step="sync", message=f"Refused: {reason}")
    return _kv(
        {
            "ok": True,
            "school": result["schoolName"],
            "school_code": result["schoolCode"],
            "healthy": result["healthy"],
            "items": result["counts"].get("items", 0),
            "movements": result["counts"].get("stock_movements", 0),
            "unsynced": result["unsynced"],
            "synced": replay["accepted"],
            "refused": replay["rejected"],
            "sync_state": replay["state"],
            "message": replay["message"],
        }
    )


# --------------------------------------------------------------------------- #
# Admin API
# --------------------------------------------------------------------------- #


class LinkBody(BaseModel):
    label: str = ""
    schoolCode: str = ""
    expiresDays: int = 7
    sync: bool = True
    update: bool = True
    relaunch: bool = True


def _with_commands(link: dict[str, Any], base: str) -> dict[str, Any]:
    return {**link, "commands": commands(base, link["code"])}


def _failure(exc: store.FleetError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)


@router.get("/k/{name}/updater", include_in_schema=False)
def updater_script(name: str, request: Request) -> PlainTextResponse:
    """Serves the update-agent script for the given rollout code."""
    is_ps1 = name.lower().endswith(".ps1")
    code = name[:-4] if is_ps1 else name
    try:
        store.usable_link(code.lower())
    except store.FleetError as exc:
        return _error_script("ps1" if is_ps1 else "sh", exc.message)
    fname = "kontaa-updater.ps1" if is_ps1 else "kontaa-updater.sh"
    template = (_SCRIPTS / fname).read_text("utf-8")
    body = (
        template.replace("__KONTAA_BASE__", public_base(request))
              .replace("__KONTAA_CODE__", code.lower())
    )
    if is_ps1:
        body = body.replace("\r\n", "\n").replace("\n", "\r\n")
    return PlainTextResponse(body, media_type="text/plain; charset=utf-8",
                             headers={"Cache-Control": "no-store"})


@router.post("/api/v1/fleet/agent/heartbeat", include_in_schema=False)
async def agent_heartbeat(request: Request) -> PlainTextResponse:
    """Called by the update-agent service every hour from each school computer."""
    form = await _form(request)
    code = form.get("code", "").strip().lower()
    machine_id = form.get("machine_id", "").strip()
    platform = form.get("os", "").strip().lower()
    current = form.get("version", "").strip()

    try:
        store.usable_link(code)
    except store.FleetError as exc:
        return _kv_error(exc)

    store.record_agent_heartbeat(machine_id, code, {
        "hostname": form.get("hostname", ""),
        "platform": platform,
        "version": current,
        "status": form.get("status", "ok"),
        "message": form.get("message", ""),
        "ip": _client_ip(request),
    })

    release = latest_for(platform) if platform in _INSTALLABLE else None
    update: dict[str, Any] = {
        "update_available": False, "latest": "", "url": "", "sha256": "", "size": 0, "package": "",
    }
    if release is not None:
        update["latest"] = release.version
        package = _package_of(release.filename)
        if package in _INSTALLABLE.get(platform, ()) and is_newer(release.version, current):
            update.update(
                update_available=True,
                url=f"{public_base(request)}/api/v1/app/download?file={quote(release.filename)}",
                sha256=release.sha256(),
                size=release.size,
                package=package,
            )

    return _kv({"ok": True, **update})


@router.get("/api/v1/admin/fleet")
def admin_fleet(
    request: Request,
    limit: int = Query(default=100),
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    base = public_base(request)
    return {
        "base": base,
        "links": [_with_commands(link, base) for link in store.list_links()],
        "runs": store.list_runs(limit),
        "agents": store.list_agents(),
    }


@router.post("/api/v1/admin/fleet/links")
def admin_create_link(
    body: LinkBody,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = _admin(x_admin_token, x_admin_actor, authorization)
    try:
        link = store.create_link(
            label=body.label,
            school_code=body.schoolCode,
            expires_days=body.expiresDays,
            sync=body.sync,
            update=body.update,
            relaunch=body.relaunch,
            actor=actor,
        )
    except store.FleetError as exc:
        raise _failure(exc) from exc
    return _with_commands(link, public_base(request))


@router.post("/api/v1/admin/fleet/links/{code}/revoke")
def admin_revoke_link(
    code: str,
    request: Request,
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return _with_commands(store.revoke_link(code), public_base(request))
    except store.FleetError as exc:
        raise _failure(exc) from exc


@router.get("/api/v1/admin/fleet/runs/{run_id}")
def admin_run(
    run_id: str,
    after: int = Query(default=0),
    x_admin_token: str | None = Header(default=None, alias="X-Admin-Token"),
    x_admin_actor: str | None = Header(default=None, alias="X-Admin-Actor"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    _admin(x_admin_token, x_admin_actor, authorization)
    try:
        return store.get_run(run_id, after)
    except store.FleetError as exc:
        raise _failure(exc) from exc
