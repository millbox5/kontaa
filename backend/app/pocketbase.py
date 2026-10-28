"""Minimal PocketBase client for the activation switch.

The licensing service is the only place that needs superuser access besides the
admin panel. It reads ``schools.licence_active``/``licence_seats`` and keeps the
``licence_devices`` collection in step with each computer that checks in.

Configuration is deliberately optional: an older deployment without PB_* keeps
serving legacy activation codes, while the new check-in endpoint answers 503 and
the app falls back to its cached state.
"""

from __future__ import annotations

import logging
import threading
from datetime import datetime, timezone
from typing import Any
from urllib.parse import quote

import httpx

from app.settings import settings

log = logging.getLogger("pocketbase")

LICENCE_DEVICES = "licence_devices"

SCHOOL_FIELDS = [
    {"name": "licence_active", "type": "bool"},
    {
        "name": "licence_seats",
        "type": "number",
        "onlyInt": True,
        "min": 0,
        "max": 500,
    },
    {"name": "licence_plan", "type": "text"},
]

DEVICE_FIELDS = [
    {"name": "install_id", "type": "text"},
    {"name": "machine_id", "type": "text"},
    {"name": "device_label", "type": "text"},
    {"name": "app_version", "type": "text"},
    {"name": "kind", "type": "text"},
    {"name": "status", "type": "text"},
    {"name": "last_seen_at", "type": "date"},
]

RULE_FIELDS = ("listRule", "viewRule", "createRule", "updateRule", "deleteRule")


class PocketBaseError(RuntimeError):
    """PocketBase answered, but not with something this service can use."""


class PocketBaseUnavailable(PocketBaseError):
    """No URL/login, or the host could not be reached."""


class PocketBaseAuthError(PocketBaseError):
    """The app user's token was not accepted by PocketBase."""


def enabled() -> bool:
    return bool(
        settings.pb_url.strip()
        and (
            settings.pb_admin_token.strip()
            or (settings.pb_admin_email.strip() and settings.pb_admin_password)
        )
    )


def _filter(value: str) -> str:
    return value.replace("\\", "\\\\").replace("'", "\\'")


def relation_id(value: Any) -> str:
    if isinstance(value, list):
        return str(value[0] or "") if value else ""
    return str(value or "")


class PocketBaseClient:
    def __init__(
        self,
        *,
        base_url: str | None = None,
        admin_email: str | None = None,
        admin_password: str | None = None,
        admin_token: str | None = None,
        timeout: float | None = None,
        transport: httpx.BaseTransport | None = None,
    ) -> None:
        self.base_url = (base_url if base_url is not None else settings.pb_url).rstrip("/")
        self.admin_email = (
            admin_email if admin_email is not None else settings.pb_admin_email
        ).strip()
        self.admin_password = (
            admin_password if admin_password is not None else settings.pb_admin_password
        )
        self._admin_token = (
            admin_token if admin_token is not None else settings.pb_admin_token
        ).strip()
        self._timeout = timeout or float(settings.pb_timeout_seconds)
        self._http = httpx.Client(timeout=self._timeout, transport=transport)
        self._lock = threading.Lock()
        self._schema_lock = threading.Lock()
        self._schema_ready = False

    # --------------------------------------------------------------- plumbing
    def _url(self, path: str) -> str:
        return f"{self.base_url}{path}"

    def _raw(
        self,
        method: str,
        path: str,
        *,
        token: str = "",
        **kwargs: Any,
    ) -> httpx.Response:
        headers = {"accept": "application/json"}
        if token:
            headers["authorization"] = token
        try:
            return self._http.request(
                method, self._url(path), headers=headers, **kwargs
            )
        except httpx.HTTPError as exc:
            raise PocketBaseUnavailable(
                f"PocketBase could not be reached at {self.base_url}."
            ) from exc

    def _admin_auth(self) -> str:
        with self._lock:
            if self._admin_token:
                return self._admin_token
            if not (self.admin_email and self.admin_password):
                raise PocketBaseUnavailable(
                    "PocketBase activation is not configured. Set PB_URL and "
                    "PB_ADMIN_EMAIL/PB_ADMIN_PASSWORD (or PB_ADMIN_TOKEN)."
                )
            response = self._raw(
                "POST",
                "/api/collections/_superusers/auth-with-password",
                json={"identity": self.admin_email, "password": self.admin_password},
            )
            if response.status_code >= 400:
                raise PocketBaseUnavailable(
                    "PocketBase refused the admin login. Check PB_ADMIN_EMAIL "
                    "and PB_ADMIN_PASSWORD."
                )
            self._admin_token = str(response.json().get("token") or "")
            if not self._admin_token:
                raise PocketBaseUnavailable("PocketBase returned no admin token.")
            return self._admin_token

    def _admin(
        self, method: str, path: str, *, retry: bool = True, **kwargs: Any
    ) -> httpx.Response:
        response = self._raw(method, path, token=self._admin_auth(), **kwargs)
        if response.status_code == 401 and retry:
            with self._lock:
                self._admin_token = ""
            return self._admin(method, path, retry=False, **kwargs)
        return response

    def _json(self, response: httpx.Response, what: str) -> Any:
        if response.status_code >= 400:
            detail = response.text[:300]
            raise PocketBaseError(
                f"PocketBase could not {what} (HTTP {response.status_code}): {detail}"
            )
        if not response.content:
            return {}
        try:
            return response.json()
        except ValueError as exc:
            raise PocketBaseError(f"PocketBase returned non-JSON for {what}.") from exc

    # ---------------------------------------------------------------- schema
    def ensure_schema(self) -> None:
        if self._schema_ready:
            return
        with self._schema_lock:
            if self._schema_ready:
                return
            schools = self._collection("schools")
            self._add_fields(schools, SCHOOL_FIELDS, close_rules=False, what="schools")
            try:
                devices = self._collection(LICENCE_DEVICES)
            except PocketBaseError as exc:
                if "HTTP 404" not in str(exc):
                    raise
                try:
                    self._create_devices(schools["id"])
                except PocketBaseError:
                    # The panel may have created it between the read and the
                    # create. Re-read; this raises if it really is missing.
                    pass
                devices = self._collection(LICENCE_DEVICES)
            relation = {
                "name": "school",
                "type": "relation",
                "collectionId": schools["id"],
                "maxSelect": 1,
                "cascadeDelete": False,
            }
            self._add_fields(
                devices,
                [relation, *DEVICE_FIELDS],
                close_rules=True,
                what=LICENCE_DEVICES,
            )
            self._schema_ready = True

    def _collection(self, name: str) -> dict[str, Any]:
        response = self._admin("GET", f"/api/collections/{quote(name)}")
        if response.status_code == 404:
            raise PocketBaseError(f'PocketBase collection "{name}" was not found (HTTP 404).')
        data = self._json(response, f"read the {name} collection")
        return data if isinstance(data, dict) else {}

    def _add_fields(
        self,
        meta: dict[str, Any],
        fields: list[dict[str, Any]],
        *,
        close_rules: bool,
        what: str,
    ) -> None:
        existing = meta.get("fields")
        existing = existing if isinstance(existing, list) else []
        present = {
            str(field.get("name"))
            for field in existing
            if isinstance(field, dict) and field.get("name")
        }
        missing = [field for field in fields if field["name"] not in present]
        open_rules = (
            [rule for rule in RULE_FIELDS if meta.get(rule) is not None]
            if close_rules
            else []
        )
        if not missing and not open_rules:
            return
        body: dict[str, Any] = {
            "fields": [*existing, *missing],
            **{rule: None for rule in open_rules},
        }
        response = self._admin(
            "PATCH", f"/api/collections/{quote(str(meta['id']))}", json=body
        )
        self._json(response, f"repair the {what} collection")

    def _create_devices(self, school_collection_id: str) -> None:
        fields = [
            {
                "name": "school",
                "type": "relation",
                "collectionId": school_collection_id,
                "maxSelect": 1,
                "cascadeDelete": False,
            },
            *DEVICE_FIELDS,
        ]
        response = self._admin(
            "POST",
            "/api/collections",
            json={
                "type": "base",
                "name": LICENCE_DEVICES,
                "fields": fields,
                "listRule": None,
                "viewRule": None,
                "createRule": None,
                "updateRule": None,
                "deleteRule": None,
            },
        )
        self._json(response, f"create the {LICENCE_DEVICES} collection")

    # --------------------------------------------------------------- records
    def get_school(self, school_id: str) -> dict[str, Any] | None:
        self.ensure_schema()
        response = self._admin(
            "GET", f"/api/collections/schools/records/{quote(school_id)}"
        )
        if response.status_code == 404:
            return None
        data = self._json(response, "read the school")
        return data if isinstance(data, dict) else None

    def get_school_by_code(self, code: str) -> dict[str, Any] | None:
        self.ensure_schema()
        response = self._admin(
            "GET",
            "/api/collections/schools/records",
            params={
                "filter": f"code = '{_filter(code.strip())}'",
                "perPage": 1,
            },
        )
        data = self._json(response, "look up the school")
        items = data.get("items") if isinstance(data, dict) else None
        return items[0] if items else None

    def update_school_licence(
        self,
        school_id: str,
        *,
        active: bool,
        seats: int,
        plan: str | None = None,
    ) -> dict[str, Any]:
        self.ensure_schema()
        body: dict[str, Any] = {
            "licence_active": bool(active),
            "licence_seats": int(seats),
        }
        if plan:
            body["licence_plan"] = plan
        response = self._admin(
            "PATCH",
            f"/api/collections/schools/records/{quote(school_id)}",
            json=body,
        )
        data = self._json(response, "update the school licence")
        return data if isinstance(data, dict) else {}

    def verify_user_token(self, user_id: str, token: str) -> dict[str, Any]:
        response = self._raw(
            "GET",
            f"/api/collections/users/records/{quote(user_id)}",
            token=token,
        )
        if response.status_code in (400, 401, 403, 404):
            raise PocketBaseAuthError("The school account is not signed in.")
        data = self._json(response, "verify the school account")
        return data if isinstance(data, dict) else {}

    def find_device(self, school_id: str, install_id: str) -> dict[str, Any] | None:
        self.ensure_schema()
        response = self._admin(
            "GET",
            f"/api/collections/{LICENCE_DEVICES}/records",
            params={
                "filter": (
                    f"school = '{_filter(school_id)}' && "
                    f"install_id = '{_filter(install_id)}'"
                ),
                "perPage": 1,
            },
        )
        data = self._json(response, "look up the device")
        items = data.get("items") if isinstance(data, dict) else None
        return items[0] if items else None

    def count_computers(self, school_id: str) -> int:
        self.ensure_schema()
        response = self._admin(
            "GET",
            f"/api/collections/{LICENCE_DEVICES}/records",
            params={
                "filter": (
                    f"school = '{_filter(school_id)}' && "
                    "status = 'active' && kind != 'phone'"
                ),
                "perPage": 1,
            },
        )
        data = self._json(response, "count the active devices")
        try:
            return int(data.get("totalItems", 0))
        except (TypeError, ValueError):
            return 0

    def upsert_device(
        self,
        *,
        school_id: str,
        install_id: str,
        machine_id: str,
        device_label: str,
        app_version: str,
        kind: str,
    ) -> dict[str, Any]:
        self.ensure_schema()
        now = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
        body = {
            "school": school_id,
            "install_id": install_id,
            "machine_id": machine_id,
            "device_label": device_label,
            "app_version": app_version,
            "kind": kind,
            "last_seen_at": now,
        }
        existing = self.find_device(school_id, install_id)
        if existing:
            response = self._admin(
                "PATCH",
                f"/api/collections/{LICENCE_DEVICES}/records/{quote(str(existing['id']))}",
                json=body,
            )
        else:
            response = self._admin(
                "POST",
                f"/api/collections/{LICENCE_DEVICES}/records",
                json={**body, "status": "active"},
            )
        data = self._json(response, "save the device")
        return data if isinstance(data, dict) else {}


_client: PocketBaseClient | None = None
_client_lock = threading.Lock()


def client() -> PocketBaseClient:
    """The process-wide client, created once so the admin token is reused."""
    global _client
    with _client_lock:
        if _client is None:
            _client = PocketBaseClient()
        return _client


def reset_client() -> None:
    """Only tests and a settings reload need this."""
    global _client
    with _client_lock:
        _client = None
