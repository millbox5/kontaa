"""Play OAuth and signing credentials saved straight into GitHub Actions.

The publish workflow reads Google OAuth refresh credentials or a legacy
service account, plus the upload keystore and its passwords. Values are
encrypted with the repository's own public key (a libsodium sealed box) and
written through GitHub's secrets API.

"Secret on save" is GitHub's property, not ours: an Actions secret can be
replaced but never read back, and the list endpoint only reports whether a
name exists and when it was last updated. Nothing here keeps a copy — the
panel is asked to warn operators to keep their own backup of the keystore —
and no value is ever logged or returned.
"""

from __future__ import annotations

import base64
import json
from typing import Any

import httpx
from nacl.public import PublicKey, SealedBox

from app import play_admin
from app.play_admin import PlayError

#: Panel field name -> GitHub Actions secret name, in the order the panel shows them.
CREDENTIAL_FIELDS: tuple[tuple[str, str, str], ...] = (
    ("service_account_json", "GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", "Play service account key"),
    ("oauth_credentials_json", "GOOGLE_PLAY_OAUTH_JSON", "Google Play OAuth connection"),
    ("keystore_base64", "ANDROID_KEYSTORE_BASE64", "Upload keystore"),
    ("keystore_password", "ANDROID_KEYSTORE_PASSWORD", "Keystore password"),
    ("key_alias", "ANDROID_KEY_ALIAS", "Key alias"),
    ("key_password", "ANDROID_KEY_PASSWORD", "Key password"),
)

SECRET_NAMES = {secret for _field, secret, _label in CREDENTIAL_FIELDS}


def _checked_value(field: str, raw: str) -> str:
    """Validates one credential before anything leaves this server."""
    value = raw.strip() if field != "keystore_base64" else "".join(raw.split())
    if not value:
        raise PlayError(f"{_label_of(field)} is empty — paste it or leave the field alone.")

    if field == "service_account_json":
        try:
            parsed = json.loads(value)
        except ValueError as exc:
            raise PlayError(f"The service account is not valid JSON: {exc}.") from exc
        if not isinstance(parsed, dict):
            raise PlayError("The service account must be the whole JSON key file, not one value inside it.")
        missing = [k for k in ("client_email", "private_key") if not str(parsed.get(k) or "").strip()]
        if missing:
            raise PlayError(
                "This JSON is not a Play service-account key — it has no " + ", ".join(missing) + "."
            )
        if "PRIVATE KEY" not in str(parsed["private_key"]):
            raise PlayError("The service-account private_key does not look like a private key.")
        return json.dumps(parsed)

    if field == "oauth_credentials_json":
        if len(value) > 8_192:
            raise PlayError("The Google OAuth credentials are too long.")
        try:
            parsed = json.loads(value)
        except ValueError as exc:
            raise PlayError(f"The Google OAuth credentials are not valid JSON: {exc}.") from exc
        if not isinstance(parsed, dict):
            raise PlayError("The Google OAuth credentials must be a JSON object.")
        missing = [
            key
            for key in ("client_id", "client_secret", "refresh_token")
            if not isinstance(parsed.get(key), str) or not parsed[key].strip()
        ]
        if missing:
            raise PlayError("The Google OAuth credentials have no " + ", ".join(missing) + ".")
        return json.dumps(parsed)

    if field == "keystore_base64":
        try:
            decoded = base64.b64decode(value, validate=True)
        except Exception as exc:  # noqa: BLE001 - any decode failure is the same advice
            raise PlayError(
                "The keystore is not valid base64 — upload the .jks/.keystore "
                "file itself, it gets encoded for you."
            ) from exc
        if len(decoded) < 128:
            raise PlayError(f"That keystore decodes to only {len(decoded)} bytes — it is truncated or empty.")
        # GitHub stores each secret as at most 64 KB of ciphertext; a sealed
        # box adds ~112 bytes and base64 inflates by a third.
        if len(value) > 45_000:
            raise PlayError(
                f"The keystore is {len(decoded) // 1024} KB; GitHub secrets stop at 64 KB. "
                "Create a fresh upload keystore with a single key — large ones usually "
                "mean many old keys were imported."
            )
        return value

    if len(value) > 256:
        raise PlayError(f"{_label_of(field)} is too long to be a password or alias.")
    if "\n" in value or "\r" in value:
        raise PlayError(f"{_label_of(field)} must be on one line.")
    return value


def _label_of(field: str) -> str:
    for name, _secret, label in CREDENTIAL_FIELDS:
        if name == field:
            return label
    return field


def _secrets_url(path: str = "") -> str:
    repo = play_admin._require_config()
    return f"https://api.github.com/repos/{repo}/actions/secrets{path}"


def _fail(response: httpx.Response, action: str) -> PlayError:
    if response.status_code in (403, 404):
        permission = "Secrets: read" if action.startswith(("list", "read")) else "Secrets: write"
        return PlayError(
            f"GitHub refused to {action}. GITHUB_TOKEN needs {permission} "
            "on the repository (fine-grained tokens must tick that permission "
            "separately from Actions: write).",
            502,
        )
    return play_admin._github_error(response, action)


def _encrypt(public_key_b64: str, value: str) -> str:
    key = PublicKey(base64.b64decode(public_key_b64))
    return base64.b64encode(SealedBox(key).encrypt(value.encode("utf-8"))).decode("ascii")


def _client() -> httpx.AsyncClient:
    # Resolved at call time so tests can patch play_admin.github_transport once.
    return httpx.AsyncClient(timeout=30, transport=play_admin.github_transport)


async def credentials_status() -> dict[str, Any]:
    """Presence and last-update for each managed secret — values never come back."""
    async with _client() as client:
        response = await client.get(_secrets_url() + "?per_page=100", headers=play_admin._headers())
    if response.status_code >= 400:
        raise _fail(response, "list the Play secrets")

    known = {
        item.get("name"): item.get("updated_at")
        for item in response.json().get("secrets", [])
        if isinstance(item, dict)
    }
    return {
        "configured": True,
        "repo": play_admin._repo(),
        "credentials": [
            {
                "field": field,
                "secret": secret,
                "label": label,
                "present": secret in known,
                "updatedAt": known.get(secret),
            }
            for field, secret, label in CREDENTIAL_FIELDS
        ],
    }


async def save_credentials(values: dict[str, str]) -> dict[str, Any]:
    """Encrypts and writes every credential the operator actually sent.

    Empty fields are skipped, so one card can update a single password without
    re-pasting the keystore. Validation runs over all provided fields before
    the first write, so a typo late in the form cannot leave a half-saved set.
    """
    provided: dict[str, str] = {}
    for field, secret, label in CREDENTIAL_FIELDS:
        raw = values.get(field)
        if raw is None or not str(raw).strip():
            continue
        try:
            provided[secret] = _checked_value(field, str(raw))
        except PlayError as exc:
            raise PlayError(f"{label}: {exc.message}", exc.status_code) from exc

    if not provided:
        raise PlayError("Nothing to save — every credential field was left empty.")

    repo = play_admin._require_config()
    headers = play_admin._headers()
    async with _client() as client:
        key_response = await client.get(_secrets_url("/public-key"), headers=headers)
        if key_response.status_code >= 400:
            raise _fail(key_response, "read the repository's secrets public key")
        public = key_response.json()
        key_id = str(public.get("key_id") or "")
        public_key = str(public.get("key") or "")
        if not key_id or not public_key:
            raise PlayError("GitHub returned no usable secrets public key for this repository.", 502)

        for secret, value in provided.items():
            encrypted = _encrypt(public_key, value)
            response = await client.put(
                _secrets_url(f"/{secret}"),
                headers=headers,
                json={"key_id": key_id, "encrypted_value": encrypted},
            )
            if response.status_code >= 400:
                raise _fail(response, f"save {secret} on {repo}")
    # 201 on first write, 204 on replace; both mean "stored, unreadable".
    return await credentials_status()


__all__ = [
    "CREDENTIAL_FIELDS",
    "SECRET_NAMES",
    "credentials_status",
    "save_credentials",
]
