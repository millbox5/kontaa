"""Google Drive OAuth and encrypted whole-system backups."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import logging
import os
import re
import secrets
import shutil
import tempfile
import threading
import time
import zipfile
from datetime import date, datetime, time as datetime_time, timedelta, timezone
from decimal import Decimal
from pathlib import Path, PurePosixPath
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

import httpx
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

from app import db, pocketbase
from app.services import runtime_config
from app.settings import settings

log = logging.getLogger("google_drive")

DRIVE_SCOPE = "https://www.googleapis.com/auth/drive.file"
OAUTH_SCOPES = f"openid email {DRIVE_SCOPE}"
DRIVE_API = "https://www.googleapis.com/drive/v3"
DRIVE_UPLOAD_API = "https://www.googleapis.com/upload/drive/v3"
ARCHIVE_FORMAT = "kontaa-system-backup"
ARCHIVE_VERSION = 1
ENCRYPTED_HEADER = b"KONTAA-DRIVE-BACKUP-V1\x00"
BACKUP_LOCK = threading.Lock()
http_transport: httpx.BaseTransport | None = None


class DriveError(Exception):
    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def _fernet_key() -> bytes:
    value = settings.google_drive_backup_encryption_key.strip().encode("ascii", "ignore")
    try:
        key = base64.urlsafe_b64decode(value)
    except (ValueError, TypeError) as exc:
        raise DriveError(
            "Set GOOGLE_DRIVE_BACKUP_ENCRYPTION_KEY to a generated 32-byte URL-safe key."
        ) from exc
    if len(key) != 32 or base64.urlsafe_b64encode(key) != value:
        raise DriveError(
            "Set GOOGLE_DRIVE_BACKUP_ENCRYPTION_KEY to a generated 32-byte URL-safe key."
        )
    return key


def _oauth_config() -> tuple[str, str, str, str, str]:
    client_id = settings.google_drive_oauth_client_id.strip()
    client_secret = settings.google_drive_oauth_client_secret.strip()
    redirect_uri = settings.google_drive_oauth_redirect_uri.strip()
    return_url = settings.google_drive_oauth_return_url.strip()
    state_secret = settings.google_drive_oauth_state_secret.strip()
    if not all((client_id, client_secret, redirect_uri, return_url, state_secret)):
        raise DriveError(
            "Google Drive is not configured. Set GOOGLE_DRIVE_OAUTH_CLIENT_ID, "
            "GOOGLE_DRIVE_OAUTH_CLIENT_SECRET, GOOGLE_DRIVE_OAUTH_REDIRECT_URI, "
            "GOOGLE_DRIVE_OAUTH_RETURN_URL and GOOGLE_DRIVE_OAUTH_STATE_SECRET "
            "on the backend."
        , 503)
    if len(state_secret.encode()) < 32:
        raise DriveError("GOOGLE_DRIVE_OAUTH_STATE_SECRET must be at least 32 bytes.", 503)
    for label, value in (("callback URI", redirect_uri), ("return URL", return_url)):
        parsed = urlsplit(value)
        local_http = parsed.scheme == "http" and parsed.hostname in ("localhost", "127.0.0.1")
        if (
            (parsed.scheme != "https" and not local_http)
            or not parsed.hostname
            or parsed.username
            or parsed.password
            or parsed.fragment
        ):
            raise DriveError(f"The Google Drive OAuth {label} must use HTTPS.", 503)
    _fernet_key()
    return client_id, client_secret, redirect_uri, return_url, state_secret


def _seal_token(token: str) -> str:
    from cryptography.fernet import Fernet

    return Fernet(settings.google_drive_backup_encryption_key.strip().encode()).encrypt(
        token.encode()
    ).decode()


def _open_token(token: str) -> str:
    from cryptography.fernet import Fernet, InvalidToken

    try:
        return Fernet(settings.google_drive_backup_encryption_key.strip().encode()).decrypt(
            token.encode()
        ).decode()
    except (InvalidToken, ValueError) as exc:
        raise DriveError(
            "The saved Google Drive credential cannot be decrypted. Check that "
            "GOOGLE_DRIVE_BACKUP_ENCRYPTION_KEY has not changed."
        , 503) from exc


def _json_setting(name: str, default: dict[str, Any]) -> dict[str, Any]:
    raw = runtime_config.get(name)
    if not raw:
        return dict(default)
    try:
        value = json.loads(raw)
    except (TypeError, ValueError) as exc:
        raise DriveError(f"The saved {name} setting is invalid.", 500) from exc
    if not isinstance(value, dict):
        raise DriveError(f"The saved {name} setting is invalid.", 500)
    return value


def _http() -> httpx.Client:
    return httpx.Client(timeout=httpx.Timeout(600.0, connect=15.0), transport=http_transport)


def _oauth_request(url: str, *, data: dict[str, str]) -> dict[str, Any]:
    try:
        with _http() as client:
            response = client.post(url, data=data)
    except httpx.HTTPError as exc:
        raise DriveError("Google could not be reached. Check the backend's network access.", 502) from exc
    if response.status_code >= 400:
        raise DriveError("Google rejected the Drive authorization request.", 502)
    try:
        payload = response.json()
    except ValueError as exc:
        raise DriveError("Google returned an invalid authorization response.", 502) from exc
    if not isinstance(payload, dict):
        raise DriveError("Google returned an invalid authorization response.", 502)
    return payload


def _encode_state(nonce: str, timestamp: int, secret: str) -> str:
    payload = f"{timestamp}.{nonce}"
    signature = hmac.new(secret.encode(), payload.encode(), hashlib.sha256).digest()
    return base64.urlsafe_b64encode(payload.encode() + b"." + signature).decode().rstrip("=")


def _decode_state(state: str, secret: str) -> str:
    try:
        padded = state + "=" * (-len(state) % 4)
        raw = base64.urlsafe_b64decode(padded.encode())
        if len(raw) < 34 or raw[-33:-32] != b".":
            raise ValueError("invalid state separator")
        payload, signature = raw[:-33], raw[-32:]
        timestamp_raw, nonce = payload.decode().split(".", 1)
        timestamp = int(timestamp_raw)
    except (ValueError, UnicodeDecodeError) as exc:
        raise DriveError("The Google Drive authorization could not be verified.", 400) from exc
    expected = hmac.new(secret.encode(), payload, hashlib.sha256).digest()
    if not hmac.compare_digest(signature, expected) or abs(time.time() - timestamp) > 600:
        raise DriveError("The Google Drive authorization expired or could not be verified.", 400)
    return nonce


def start_oauth() -> dict[str, str]:
    client_id, _client_secret, redirect_uri, _return_url, state_secret = _oauth_config()
    nonce = secrets.token_urlsafe(32)
    state = _encode_state(nonce, int(time.time()), state_secret)
    runtime_config.set_many({"google_drive_oauth_nonce": nonce})
    query = urlencode(
        {
            "client_id": client_id,
            "redirect_uri": redirect_uri,
            "response_type": "code",
            "scope": OAUTH_SCOPES,
            "access_type": "offline",
            "prompt": "consent",
            "include_granted_scopes": "true",
            "state": state,
        }
    )
    return {"url": f"https://accounts.google.com/o/oauth2/v2/auth?{query}"}


def finish_oauth(*, code: str | None, state: str, error: str | None) -> str:
    _client_id, client_secret, redirect_uri, return_url, state_secret = _oauth_config()
    nonce = _decode_state(state, state_secret)
    stored_nonce = runtime_config.get("google_drive_oauth_nonce", "") or ""
    if not stored_nonce or not hmac.compare_digest(nonce, stored_nonce):
        raise DriveError("The Google Drive authorization has already been used or expired.", 400)
    runtime_config.set_many({"google_drive_oauth_nonce": None})
    if error or not code or len(code) > 4096:
        raise DriveError("Google Drive authorization was cancelled.", 400)

    token = _oauth_request(
        "https://oauth2.googleapis.com/token",
        data={
            "code": code,
            "client_id": settings.google_drive_oauth_client_id.strip(),
            "client_secret": client_secret,
            "redirect_uri": redirect_uri,
            "grant_type": "authorization_code",
        },
    )
    refresh_token = str(token.get("refresh_token") or "").strip()
    if not refresh_token:
        previous = runtime_config.get("google_drive_refresh_token", "") or ""
        if not previous:
            raise DriveError(
                "Google did not return a refresh token. Disconnect the app in your Google account "
                "and connect again, or check the OAuth consent settings.",
                502,
            )
        sealed = previous
    else:
        sealed = _seal_token(refresh_token)

    access_token = str(token.get("access_token") or "").strip()
    if not access_token:
        raise DriveError("Google returned no access token.", 502)
    try:
        with _http() as client:
            response = client.get(
                "https://www.googleapis.com/oauth2/v2/userinfo",
                headers={"Authorization": f"Bearer {access_token}"},
            )
        response.raise_for_status()
        email = str(response.json().get("email") or "").strip()
    except (httpx.HTTPError, ValueError) as exc:
        raise DriveError("Google authorized Drive but the account email could not be read.", 502) from exc
    runtime_config.set_many(
        {
            "google_drive_refresh_token": sealed,
            "google_drive_email": email,
        }
    )
    return email


def callback_url(result: str) -> str:
    _client_id, _client_secret, _redirect_uri, return_url, _state_secret = _oauth_config()
    parts = urlsplit(return_url)
    query = dict(parse_qsl(parts.query, keep_blank_values=True))
    query["googleDrive"] = result
    return urlunsplit((parts.scheme, parts.netloc, parts.path, urlencode(query), ""))


def status() -> dict[str, Any]:
    configured = True
    config_error = ""
    try:
        _oauth_config()
    except DriveError as exc:
        configured = False
        config_error = exc.message
    auto = runtime_config.get("google_drive_auto_backup", "0") or "0"
    return {
        "configured": configured,
        "configurationError": config_error,
        "pocketbaseConfigured": pocketbase.enabled(),
        "connected": bool(runtime_config.get("google_drive_refresh_token")),
        "email": runtime_config.get("google_drive_email", "") or "",
        "autoBackup": auto.strip().lower() in {"1", "true", "yes", "on"},
        "retentionDays": _int_setting("google_drive_retention_days", 30, 1, 365),
        "lastBackupAt": runtime_config.get("google_drive_last_backup_at", "") or "",
        "lastBackupError": runtime_config.get("google_drive_last_backup_error", "") or "",
        "job": _json_setting("google_drive_backup_job", {}),
    }


def _int_setting(name: str, default: int, lower: int, upper: int) -> int:
    try:
        result = int(runtime_config.get(name, str(default)) or default)
    except (TypeError, ValueError):
        return default
    return min(max(result, lower), upper)


def set_auto_backup(enabled: bool, retention_days: int = 30) -> dict[str, Any]:
    current = status()
    if enabled and (not current["configured"] or not current["connected"]):
        raise DriveError("Connect Google Drive before enabling automatic backups.", 400)
    if enabled and not current["pocketbaseConfigured"]:
        raise DriveError("Configure backend PocketBase access before enabling full-system backups.", 400)
    runtime_config.set_many(
        {
            "google_drive_auto_backup": "1" if enabled else "0",
            "google_drive_retention_days": str(min(max(retention_days, 1), 365)),
        }
    )
    return status()


def _access_token() -> str:
    client_id, client_secret, _redirect, _return, _state = _oauth_config()
    sealed = runtime_config.get("google_drive_refresh_token", "") or ""
    if not sealed:
        raise DriveError("Connect a Google Drive account before using Drive backups.", 400)
    refresh = _open_token(sealed)
    payload = _oauth_request(
        "https://oauth2.googleapis.com/token",
        data={
            "client_id": client_id,
            "client_secret": client_secret,
            "refresh_token": refresh,
            "grant_type": "refresh_token",
        },
    )
    access = str(payload.get("access_token") or "").strip()
    if not access:
        raise DriveError("Google did not provide an access token. Reconnect Google Drive.", 502)
    return access


def disconnect() -> None:
    sealed = runtime_config.get("google_drive_refresh_token", "") or ""
    if sealed:
        refresh = _open_token(sealed)
        try:
            with _http() as client:
                response = client.post(
                    "https://oauth2.googleapis.com/revoke",
                    data={"token": refresh},
                )
            if response.status_code >= 400:
                raise DriveError("Google could not revoke the Drive connection.", 502)
        except httpx.HTTPError as exc:
            raise DriveError("Google could not be reached to disconnect Drive.", 502) from exc
    runtime_config.set_many(
        {
            "google_drive_refresh_token": None,
            "google_drive_email": None,
            "google_drive_oauth_nonce": None,
            "google_drive_auto_backup": "0",
        }
    )


def _drive_request(method: str, path: str, *, params: dict[str, Any] | None = None,
                   json_body: Any = None) -> httpx.Response:
    token = _access_token()
    try:
        with _http() as client:
            response = client.request(
                method,
                f"{DRIVE_API}{path}",
                params=params,
                json=json_body,
                headers={"Authorization": f"Bearer {token}"},
            )
    except httpx.HTTPError as exc:
        raise DriveError("Google Drive could not be reached.", 502) from exc
    if response.status_code >= 400:
        if response.status_code in (401, 403):
            raise DriveError("Google Drive refused access. Reconnect the account and check its permissions.", 502)
        raise DriveError(f"Google Drive returned HTTP {response.status_code}.", 502)
    return response


def list_backups() -> list[dict[str, Any]]:
    if not runtime_config.get("google_drive_refresh_token"):
        return []
    files: list[dict[str, Any]] = []
    page_token = ""
    while True:
        params: dict[str, Any] = {
            "q": "trashed = false and appProperties has { key='kontaaBackup' and value='system-v1' }",
            "pageSize": 100,
            "orderBy": "createdTime desc",
            "fields": "nextPageToken,files(id,name,size,createdTime,md5Checksum)",
        }
        if page_token:
            params["pageToken"] = page_token
        payload = _drive_request("GET", "/files", params=params).json()
        files.extend(payload.get("files", []))
        page_token = str(payload.get("nextPageToken") or "")
        if not page_token:
            return files


def _download_drive_file(file_id: str, destination: Path) -> None:
    token = _access_token()
    try:
        with _http() as client:
            with client.stream(
                "GET",
                f"{DRIVE_API}/files/{file_id}",
                params={"alt": "media"},
                headers={"Authorization": f"Bearer {token}"},
            ) as response:
                if response.status_code >= 400:
                    raise DriveError(f"Google Drive could not download the backup (HTTP {response.status_code}).", 502)
                with destination.open("wb") as target:
                    os.chmod(destination, 0o600)
                    for chunk in response.iter_bytes(1024 * 1024):
                        target.write(chunk)
    except httpx.HTTPError as exc:
        raise DriveError("Google Drive could not be reached to download the backup.", 502) from exc


def _encrypt_file(source: Path, destination: Path) -> None:
    key = _fernet_key()
    nonce = secrets.token_bytes(12)
    encryptor = Cipher(algorithms.AES(key), modes.GCM(nonce)).encryptor()
    with source.open("rb") as src, destination.open("wb") as dst:
        os.chmod(destination, 0o600)
        dst.write(ENCRYPTED_HEADER + nonce)
        while chunk := src.read(1024 * 1024):
            dst.write(encryptor.update(chunk))
        dst.write(encryptor.finalize())
        dst.write(encryptor.tag)


def _decrypt_file(source: Path, destination: Path) -> None:
    key = _fernet_key()
    with source.open("rb") as src:
        prefix = src.read(len(ENCRYPTED_HEADER))
        if prefix != ENCRYPTED_HEADER:
            raise DriveError("This Drive file is not a Kontaa encrypted backup.")
        nonce = src.read(12)
        src.seek(0, os.SEEK_END)
        size = src.tell()
        data_start = len(ENCRYPTED_HEADER) + 12
        if size < data_start + 16:
            raise DriveError("The encrypted backup is incomplete.")
        src.seek(size - 16)
        tag = src.read(16)
        remaining = size - data_start - 16
        src.seek(data_start)
        decryptor = Cipher(algorithms.AES(key), modes.GCM(nonce, tag)).decryptor()
        try:
            with destination.open("wb") as dst:
                os.chmod(destination, 0o600)
                while remaining:
                    chunk = src.read(min(1024 * 1024, remaining))
                    if not chunk:
                        raise DriveError("The encrypted backup is truncated.")
                    remaining -= len(chunk)
                    dst.write(decryptor.update(chunk))
                dst.write(decryptor.finalize())
        except DriveError:
            destination.unlink(missing_ok=True)
            raise
        except Exception as exc:
            destination.unlink(missing_ok=True)
            raise DriveError("Backup integrity verification failed; nothing was restored.", 400) from exc


def _safe_key(path: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,63}", path):
        raise DriveError("The backup contains an invalid MySQL table name.", 400)
    return f"`{path}`"


def _encode_value(value: Any) -> Any:
    if isinstance(value, datetime):
        return {"__kontaa_type__": "datetime", "value": value.isoformat()}
    if isinstance(value, date):
        return {"__kontaa_type__": "date", "value": value.isoformat()}
    if isinstance(value, datetime_time):
        return {"__kontaa_type__": "time", "value": value.isoformat()}
    if isinstance(value, timedelta):
        return {"__kontaa_type__": "timedelta", "value": value.total_seconds()}
    if isinstance(value, Decimal):
        return {"__kontaa_type__": "decimal", "value": str(value)}
    if isinstance(value, (bytes, bytearray, memoryview)):
        return {"__kontaa_type__": "bytes", "value": base64.b64encode(bytes(value)).decode()}
    return value


def _decode_value(value: Any) -> Any:
    if not isinstance(value, dict) or "__kontaa_type__" not in value:
        return value
    kind, raw = value["__kontaa_type__"], value.get("value")
    if kind == "datetime":
        return datetime.fromisoformat(raw)
    if kind == "date":
        return date.fromisoformat(raw)
    if kind == "time":
        return datetime_time.fromisoformat(raw)
    if kind == "timedelta":
        return timedelta(seconds=float(raw))
    if kind == "decimal":
        return Decimal(raw)
    if kind == "bytes":
        return base64.b64decode(raw, validate=True)
    raise DriveError("The backup contains an unknown MySQL value type.", 400)


def _dump_mysql(target: Path) -> dict[str, Any]:
    if not db.enabled():
        raise DriveError("MySQL is not configured; no complete system backup can be made.", 503)
    from pymysql.cursors import SSDictCursor

    tables: list[dict[str, Any]] = []
    target.mkdir(parents=True, exist_ok=True)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
            conn.begin()
            cur.execute(
                "SELECT TABLE_NAME FROM information_schema.TABLES "
                "WHERE TABLE_SCHEMA=%s AND TABLE_TYPE='BASE TABLE' ORDER BY TABLE_NAME",
                (settings.mysql_database,),
            )
            names = [str(row["TABLE_NAME"]) for row in cur.fetchall()]
        try:
            for name in names:
                quoted = _safe_key(name)
                with conn.cursor() as cur:
                    cur.execute(f"SHOW CREATE TABLE {quoted}")
                    create_sql = str(cur.fetchone()["Create Table"])
                    cur.execute(f"SHOW COLUMNS FROM {quoted}")
                    columns = [
                        str(row["Field"])
                        for row in cur.fetchall()
                        if "generated" not in str(row.get("Extra", "")).lower()
                    ]
                data_name = f"mysql/{name}.jsonl"
                row_count = 0
                with (target / f"{name}.jsonl").open("w", encoding="utf-8") as out:
                    with conn.cursor(SSDictCursor) as cur:
                        fields = ", ".join(f"`{field}`" for field in columns)
                        cur.execute(f"SELECT {fields} FROM {quoted}")
                        for row in cur:
                            out.write(
                                json.dumps([_encode_value(row[field]) for field in columns],
                                           ensure_ascii=False, separators=(",", ":"))
                                + "\n"
                            )
                            row_count += 1
                (target / f"{name}.sql").write_text(create_sql, encoding="utf-8")
                tables.append(
                    {
                        "name": name,
                        "columns": columns,
                        "rows": row_count,
                        "data": data_name,
                        "schema": f"mysql/{name}.sql",
                    }
                )
        finally:
            conn.rollback()
    return {"tables": tables}


def _pocketbase_backup(temp_dir: Path) -> tuple[Path, str]:
    if not pocketbase.enabled():
        raise DriveError(
            "PocketBase is not configured on the backend. Set PB_URL and a superuser "
            "login/token before creating a whole-system backup.",
            503,
        )
    pb = pocketbase.client()
    name = f"kontaa_drive_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}.zip"
    response = pb._admin("POST", "/api/backups", json={"name": name})
    pb._json(response, "create a PocketBase backup")

    backup = None
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        listed = pb._json(pb._admin("GET", "/api/backups"), "list PocketBase backups")
        backup = next((item for item in listed if item.get("key") == name), None)
        if backup:
            break
        time.sleep(1)
    if not backup:
        raise DriveError("PocketBase did not finish its backup within three minutes.", 504)

    token = pb._json(pb._admin("POST", "/api/files/token"), "get a PocketBase file token")
    file_token = str(token.get("token") or "")
    if not file_token:
        raise DriveError("PocketBase returned no file download token.", 502)
    path = temp_dir / "pocketbase.zip"
    try:
        with pb._http.stream(
            "GET",
            pb._url(f"/api/backups/{name}"),
            params={"token": file_token},
            headers={"accept": "application/zip"},
        ) as response:
            if response.status_code >= 400:
                raise DriveError(
                    f"PocketBase backup download failed (HTTP {response.status_code}).", 502
                )
            with path.open("wb") as target:
                os.chmod(path, 0o600)
                first = True
                for chunk in response.iter_bytes(1024 * 1024):
                    if first and not chunk.startswith(b"PK"):
                        raise DriveError("PocketBase returned an invalid backup archive.", 502)
                    first = False
                    target.write(chunk)
                if first:
                    raise DriveError("PocketBase returned an empty backup archive.", 502)
    except httpx.HTTPError as exc:
        raise DriveError("PocketBase backup download failed.", 502) from exc
    return path, name


def _path_for(configured: str) -> Path:
    path = Path(configured)
    return path if path.is_absolute() else Path(__file__).resolve().parents[1] / path


def _add_directory(zf: zipfile.ZipFile, source: Path, prefix: str, manifest: dict[str, str]) -> None:
    if not source.exists():
        return
    if source.is_symlink() or not source.is_dir():
        raise DriveError(f"Backup data path is not a directory: {source}.", 500)
    for file in source.rglob("*"):
        if file.is_symlink():
            continue
        if file.is_file():
            relative = file.relative_to(source).as_posix()
            member = f"files/{prefix}/{relative}"
            zf.write(file, member)
            digest = hashlib.sha256()
            with file.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            manifest[member] = digest.hexdigest()


def _create_archive(destination: Path) -> str:
    if not db.enabled() or not pocketbase.enabled():
        raise DriveError("A full backup requires both MySQL and PocketBase to be configured.", 503)
    with tempfile.TemporaryDirectory(prefix="kontaa-drive-") as work:
        temp = Path(work)
        os.chmod(temp, 0o700)
        mysql_dir = temp / "mysql"
        mysql_manifest = _dump_mysql(mysql_dir)
        pocketbase_path, pocketbase_name = _pocketbase_backup(temp)
        files_manifest: dict[str, str] = {}
        data_root = _path_for(settings.backup_data_dir)
        releases_root = _path_for(settings.releases_dir)
        raw_zip = temp / "system.zip"
        with zipfile.ZipFile(raw_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=3) as archive:
            for table in mysql_manifest["tables"]:
                for key in ("schema", "data"):
                    file_path = mysql_dir / Path(table[key]).name
                    archive.write(file_path, table[key])
                    files_manifest[table[key]] = _sha256_file(file_path)
            archive.write(pocketbase_path, "pocketbase.zip")
            files_manifest["pocketbase.zip"] = _sha256_file(pocketbase_path)
            _add_directory(archive, data_root, "data", files_manifest)
            _add_directory(archive, releases_root, "releases", files_manifest)
            manifest = {
                "format": ARCHIVE_FORMAT,
                "version": ARCHIVE_VERSION,
                "createdAt": datetime.now(timezone.utc).isoformat(),
                "database": mysql_manifest,
                "pocketbaseBackup": pocketbase_name,
                "files": files_manifest,
            }
            archive.writestr(
                "manifest.json",
                json.dumps(manifest, separators=(",", ":"), ensure_ascii=False),
            )
        _encrypt_file(raw_zip, destination)
    return pocketbase_name


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _upload_drive_file(source: Path, name: str) -> dict[str, Any]:
    token = _access_token()
    metadata = {
        "name": name,
        "mimeType": "application/octet-stream",
        "appProperties": {"kontaaBackup": "system-v1"},
    }
    try:
        with _http() as client:
            start = client.post(
                f"{DRIVE_UPLOAD_API}/files",
                params={"uploadType": "resumable", "fields": "id,name,size,createdTime,md5Checksum"},
                json=metadata,
                headers={
                    "Authorization": f"Bearer {token}",
                    "X-Upload-Content-Type": "application/octet-stream",
                    "X-Upload-Content-Length": str(source.stat().st_size),
                },
            )
            if start.status_code >= 400:
                raise DriveError(f"Google Drive could not start the upload (HTTP {start.status_code}).", 502)
            upload_url = start.headers.get("location")
            upload_parts = urlsplit(upload_url or "")
            if (
                upload_parts.scheme != "https"
                or upload_parts.hostname not in ("www.googleapis.com", "content.googleapis.com")
                or upload_parts.username
                or upload_parts.password
            ):
                raise DriveError("Google Drive returned an invalid upload URL.", 502)
            size = source.stat().st_size
            if size < 1:
                raise DriveError("The encrypted backup is empty; it was not uploaded.", 500)
            with source.open("rb") as file:
                result = client.put(
                    upload_url,
                    content=file,
                    headers={
                        "Authorization": f"Bearer {token}",
                        "Content-Type": "application/octet-stream",
                        "Content-Length": str(size),
                        "Content-Range": f"bytes 0-{size - 1}/{size}",
                    },
                )
            if result.status_code not in (200, 201):
                raise DriveError(f"Google Drive could not save the backup (HTTP {result.status_code}).", 502)
            return result.json()
    except httpx.HTTPError as exc:
        raise DriveError("The encrypted backup could not be uploaded to Google Drive.", 502) from exc


def _delete_drive_file(file_id: str) -> None:
    _drive_request("DELETE", f"/files/{file_id}")


def _prune_backups() -> None:
    keep = _int_setting("google_drive_retention_days", 30, 1, 365)
    cutoff = datetime.now(timezone.utc).timestamp() - keep * 86400
    for item in list_backups():
        created = str(item.get("createdTime") or "")
        try:
            stamp = datetime.fromisoformat(created.replace("Z", "+00:00")).timestamp()
        except ValueError:
            continue
        if stamp < cutoff:
            _delete_drive_file(str(item["id"]))


def _create_uploaded_backup(prefix: str = "kontaa-system") -> dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix="kontaa-drive-upload-") as directory:
        encrypted = Path(directory) / "kontaa-backup.kbackup"
        timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        _create_archive(encrypted)
        name = f"{prefix}-{timestamp}.kbackup"
        saved = _upload_drive_file(encrypted, name)
        return {
            "id": str(saved.get("id") or ""),
            "name": str(saved.get("name") or name),
            "createdTime": str(saved.get("createdTime") or ""),
            "size": int(saved.get("size") or 0),
        }


def create_backup() -> dict[str, Any]:
    result = _create_uploaded_backup()
    runtime_config.set_many(
        {
            "google_drive_last_backup_at": datetime.now(timezone.utc).isoformat(),
            "google_drive_last_backup_error": None,
        }
    )
    try:
        _prune_backups()
    except Exception:
        log.exception("The system backup is safe in Drive, but retention cleanup failed")
        result["warning"] = "The backup was uploaded, but old backup cleanup failed."
    return result


def _manifest(archive: zipfile.ZipFile) -> dict[str, Any]:
    try:
        info = archive.getinfo("manifest.json")
        if info.file_size > 4 * 1024 * 1024:
            raise DriveError("Backup manifest is too large.")
        manifest = json.loads(archive.read(info))
    except (KeyError, ValueError, zipfile.BadZipFile) as exc:
        raise DriveError("The Drive file is not a valid Kontaa system backup.", 400) from exc
    members = archive.namelist()
    if len(members) != len(set(members)):
        raise DriveError("The backup contains duplicate file entries.", 400)
    if (
        not isinstance(manifest, dict)
        or manifest.get("format") != ARCHIVE_FORMAT
        or manifest.get("version") != ARCHIVE_VERSION
        or not isinstance(manifest.get("files"), dict)
        or not isinstance(manifest.get("database"), dict)
    ):
        raise DriveError("The Drive backup format or version is not supported.", 400)
    required_members = {"pocketbase.zip"}
    for table in manifest["database"].get("tables", []):
        if not isinstance(table, dict):
            raise DriveError("The MySQL table manifest is invalid.", 400)
        required_members.update((str(table.get("data") or ""), str(table.get("schema") or "")))
    if not required_members.issubset(manifest["files"]):
        raise DriveError("The backup manifest is missing required system files.", 400)
    for member, digest in manifest["files"].items():
        if not isinstance(member, str) or not isinstance(digest, str):
            raise DriveError("The backup manifest is malformed.", 400)
        path = PurePosixPath(member)
        if path.is_absolute() or ".." in path.parts or member not in members:
            raise DriveError("The backup contains an unsafe or missing file path.", 400)
        hasher = hashlib.sha256()
        try:
            with archive.open(member) as content:
                for block in iter(lambda: content.read(1024 * 1024), b""):
                    hasher.update(block)
        except (KeyError, OSError, zipfile.BadZipFile) as exc:
            raise DriveError(f"Backup integrity verification failed for {member}.", 400) from exc
        if not hmac.compare_digest(hasher.hexdigest(), digest):
            raise DriveError(f"Backup integrity verification failed for {member}.", 400)
    return manifest


def _restore_mysql(archive: zipfile.ZipFile, database: dict[str, Any]) -> None:
    if not db.enabled():
        raise DriveError("MySQL is unavailable; nothing was restored.", 503)
    tables = database.get("tables")
    if not isinstance(tables, list) or not tables:
        raise DriveError("The backup has no MySQL tables.", 400)
    seen: set[str] = set()
    parsed: list[tuple[str, list[str], str, int]] = []
    for table in tables:
        if not isinstance(table, dict):
            raise DriveError("The MySQL table manifest is invalid.", 400)
        name = str(table.get("name") or "")
        _safe_key(name)
        columns = table.get("columns")
        data_name = str(table.get("data") or "")
        rows = table.get("rows")
        if (
            name in seen
            or not isinstance(columns, list)
            or not columns
            or not isinstance(rows, int)
            or rows < 0
        ):
            raise DriveError("The MySQL table manifest is invalid.", 400)
        seen.add(name)
        if not all(isinstance(column, str) and re.fullmatch(r"[A-Za-z0-9_]+", column) for column in columns):
            raise DriveError("The MySQL table manifest contains invalid columns.", 400)
        if len(set(columns)) != len(columns):
            raise DriveError("The MySQL table manifest contains duplicate columns.", 400)
        parsed.append((name, columns, data_name, rows))

    # Validate that the current schema can accept the archived data before any
    # live rows are changed. Application schema migrations remain in place.
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT TABLE_NAME, ENGINE FROM information_schema.TABLES "
                "WHERE TABLE_SCHEMA=%s AND TABLE_TYPE='BASE TABLE'",
                (settings.mysql_database,),
            )
            table_rows = cur.fetchall()
            current_tables = {str(row["TABLE_NAME"]) for row in table_rows}
            if any(str(row.get("ENGINE") or "").upper() != "INNODB" for row in table_rows):
                raise DriveError(
                    "Safe transactional restore requires every MySQL table to use InnoDB.",
                    409,
                )
            if not seen.issubset(current_tables):
                raise DriveError("The backup contains tables missing from the current MySQL schema.", 409)
            for name, columns, _, _ in parsed:
                cur.execute(f"SHOW COLUMNS FROM {_safe_key(name)}")
                current_columns = {str(row["Field"]) for row in cur.fetchall()}
                if not set(columns).issubset(current_columns):
                    raise DriveError(
                        f"The current MySQL schema is incompatible with backup table {name}.",
                        409,
                    )

    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute("SET FOREIGN_KEY_CHECKS=0")
            for name in current_tables:
                cur.execute(f"DELETE FROM {_safe_key(name)}")
            for name, columns, data_name, expected_rows in parsed:
                try:
                    rows = archive.open(data_name)
                except KeyError as exc:
                    raise DriveError(f"MySQL data for {name} is missing from the backup.", 400) from exc
                quoted_columns = ", ".join(f"`{column}`" for column in columns)
                statement = (
                    f"INSERT INTO {_safe_key(name)} ({quoted_columns}) "
                    f"VALUES ({', '.join(['%s'] * len(columns))})"
                )
                batch: list[tuple[Any, ...]] = []
                restored_rows = 0
                with rows:
                    for line in rows:
                        try:
                            values = json.loads(line)
                        except ValueError as exc:
                            raise DriveError(f"MySQL data for {name} is corrupt.", 400) from exc
                        if not isinstance(values, list) or len(values) != len(columns):
                            raise DriveError(f"MySQL data for {name} does not match its schema.", 400)
                        batch.append(tuple(_decode_value(value) for value in values))
                        restored_rows += 1
                        if len(batch) >= 100:
                            cur.executemany(statement, batch)
                            batch.clear()
                    if batch:
                        cur.executemany(statement, batch)
                if restored_rows != expected_rows:
                    raise DriveError(f"MySQL row count for {name} does not match the backup manifest.", 400)
            cur.execute("SET FOREIGN_KEY_CHECKS=1")


def _safe_extract(archive: zipfile.ZipFile, member: str, destination: Path) -> None:
    path = PurePosixPath(member)
    if path.is_absolute() or ".." in path.parts or not path.parts:
        raise DriveError("The backup contains an unsafe file path.", 400)
    output = destination.joinpath(*path.parts)
    output.parent.mkdir(parents=True, exist_ok=True)
    with archive.open(member) as src, output.open("wb") as dst:
        shutil.copyfileobj(src, dst, length=1024 * 1024)
    os.chmod(output, 0o600)


def _stage_backend_files(archive: zipfile.ZipFile, stage: Path) -> list[tuple[Path, Path, Path]]:
    roots = [
        ("data", _path_for(settings.backup_data_dir)),
        ("releases", _path_for(settings.releases_dir)),
    ]
    swaps: list[tuple[Path, Path, Path]] = []
    for label, target in roots:
        if target == Path(target.anchor) or target.is_symlink():
            raise DriveError(f"Refusing to restore unsafe backend data path {target}.", 400)
        staged = stage / f"new-{label}"
        old = stage / f"old-{label}"
        staged.mkdir(parents=True, exist_ok=True)
        prefix = f"files/{label}/"
        for member in archive.namelist():
            if member.startswith(prefix) and not member.endswith("/"):
                _safe_extract(archive, member[len(prefix):], staged)
        swaps.append((target, staged, old))
    return swaps


def _restore_pocketbase(archive: zipfile.ZipFile, work: Path) -> None:
    name = f"kontaa_restore_{secrets.token_hex(8)}.zip"
    pb = pocketbase.client()
    try:
        with archive.open("pocketbase.zip") as backup_data:
            if backup_data.read(2) != b"PK":
                raise DriveError("The backup's PocketBase archive is invalid.", 400)
            backup_data.seek(0)
            response = pb._admin(
                "POST",
                "/api/backups/upload",
                files={"file": (name, backup_data, "application/zip")},
            )
            pb._json(response, "upload the PocketBase restore archive")
    except (KeyError, OSError, zipfile.BadZipFile) as exc:
        raise DriveError("The backup's PocketBase archive is invalid.", 400) from exc
    response = pb._admin("POST", f"/api/backups/{name}/restore")
    pb._json(response, "restore the PocketBase backup")


def restore_backup(file_id: str, expected_name: str) -> dict[str, Any]:
    if not pocketbase.enabled():
        raise DriveError("PocketBase is unavailable; the complete system cannot be restored.", 503)
    item = next((entry for entry in list_backups() if entry.get("id") == file_id), None)
    if item is None:
        raise DriveError("That Drive backup no longer exists.", 404)
    if not hmac.compare_digest(str(item.get("name") or ""), expected_name):
        raise DriveError("Type the exact backup filename to confirm the restore.", 400)
    safety_copy: dict[str, Any] | None = None
    try:
        with tempfile.TemporaryDirectory(prefix="kontaa-drive-restore-") as directory:
            work = Path(directory)
            os.chmod(work, 0o700)
            encrypted = work / "download.kbackup"
            raw = work / "restore.zip"
            _download_drive_file(file_id, encrypted)
            _decrypt_file(encrypted, raw)
            with zipfile.ZipFile(raw) as archive:
                manifest = _manifest(archive)
                # Ensure the complete restore point exists before writing it.
                if "pocketbase.zip" not in archive.namelist() or "database" not in manifest:
                    raise DriveError("This backup is missing required system data.", 400)
                # This point-in-time safety copy lets an operator recover if a
                # later restore step fails after one store has been replaced.
                safety_copy = _create_uploaded_backup("kontaa-before-restore")
                runtime_config.set_many(
                    {"google_drive_last_backup_at": datetime.now(timezone.utc).isoformat()}
                )
                staged = _stage_backend_files(archive, work)
                old_moved: list[tuple[Path, Path]] = []
                installed: list[Path] = []
                try:
                    for target, new, old in staged:
                        target.parent.mkdir(parents=True, exist_ok=True)
                        if target.exists():
                            target.rename(old)
                            old_moved.append((target, old))
                        new.rename(target)
                        installed.append(target)
                    _restore_mysql(archive, manifest["database"])
                    runtime_config.invalidate()
                except Exception:
                    for target in reversed(installed):
                        if target.exists():
                            shutil.rmtree(target, ignore_errors=True)
                    for target, old in reversed(old_moved):
                        if old.exists():
                            old.rename(target)
                    raise
                # The PocketBase API restores last because it restarts its
                # service. The UI warns that this spans two independent stores.
                _restore_pocketbase(archive, work)
                runtime_config.invalidate()
                for _target, _new, old in staged:
                    shutil.rmtree(old, ignore_errors=True)
        return {
            "ok": True,
            "name": expected_name,
            "safetyCopy": (safety_copy or {}).get("name", ""),
        }
    except Exception as exc:
        if safety_copy is None:
            if isinstance(exc, DriveError):
                raise
            raise DriveError(f"The restore could not be validated: {exc}", 400) from exc
        raise DriveError(
            "Restore did not complete across all stores. A pre-restore safety backup "
            f"was saved to Drive as {safety_copy['name']}. {exc}",
            500,
        ) from exc


def start_job(
    action: str, *, file_id: str = "", expected_name: str = "", automatic: bool = False
) -> dict[str, Any]:
    if action not in {"backup", "restore"}:
        raise DriveError("Choose backup or restore.")
    current = status()
    if not current["configured"]:
        raise DriveError(current["configurationError"], 503)
    if not current["connected"]:
        raise DriveError("Connect a Google Drive account before using system backups.", 400)
    if not current["pocketbaseConfigured"]:
        raise DriveError("Configure backend PocketBase access before using full-system backups.", 400)
    if not BACKUP_LOCK.acquire(blocking=False):
        raise DriveError("A system backup or restore is already running.", 409)
    job_id = secrets.token_urlsafe(18)
    job = {
        "id": job_id,
        "action": action,
        "state": "running",
        "startedAt": datetime.now(timezone.utc).isoformat(),
        "backupName": expected_name,
        "error": "",
        "automatic": automatic,
    }
    try:
        runtime_config.set_many({"google_drive_backup_job": json.dumps(job)})
    except Exception:
        BACKUP_LOCK.release()
        raise

    def run() -> None:
        try:
            if action == "backup":
                result = create_backup()
                job.update(result)
            else:
                result = restore_backup(file_id, expected_name)
                job.update(result)
            job["state"] = "succeeded"
        except Exception as exc:
            log.exception("Google Drive %s job failed", action)
            job["state"] = "failed"
            job["error"] = exc.message if isinstance(exc, DriveError) else "The system backup operation failed."
            if action == "backup":
                runtime_config.set_many({"google_drive_last_backup_error": job["error"]})
        finally:
            job["finishedAt"] = datetime.now(timezone.utc).isoformat()
            try:
                runtime_config.set_many({"google_drive_backup_job": json.dumps(job)})
            except Exception:
                log.exception("Could not save final Google Drive job status")
            finally:
                BACKUP_LOCK.release()

    thread = threading.Thread(target=run, name=f"kontaa-drive-{action}", daemon=True)
    try:
        thread.start()
    except Exception:
        job.update(state="failed", error="The system backup worker could not start.")
        try:
            runtime_config.set_many({"google_drive_backup_job": json.dumps(job)})
        except Exception:
            log.exception("Could not save Google Drive worker-start failure")
        BACKUP_LOCK.release()
        raise
    return job


def mark_interrupted_job() -> None:
    job = _json_setting("google_drive_backup_job", {})
    if job.get("state") == "running":
        job.update(
            state="failed",
            finishedAt=datetime.now(timezone.utc).isoformat(),
            error=(
                "The operation was interrupted by a backend restart. Check the live data "
                "and use the pre-restore safety backup if a restore was in progress."
            ),
        )
        runtime_config.set_many({"google_drive_backup_job": json.dumps(job)})


def schedule_auto_backup_if_due() -> None:
    if not status()["autoBackup"] or not runtime_config.get("google_drive_refresh_token"):
        return
    now = datetime.now(timezone.utc)
    if now.hour < 2:
        return
    last = runtime_config.get("google_drive_auto_backup_day", "") or ""
    if last == now.date().isoformat():
        return
    try:
        start_job("backup", automatic=True)
    except DriveError as exc:
        if exc.status_code != 409:
            log.warning("Automatic Google Drive backup could not start: %s", exc.message)
        return
    runtime_config.set_many({"google_drive_auto_backup_day": now.date().isoformat()})
