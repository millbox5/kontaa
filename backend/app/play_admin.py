"""Publishing to Google Play, dispatched from the admin panel.

The panel starts Google OAuth and asks this server to dispatch
``.github/workflows/play.yml``. The workflow builds the signed AAB, renders the
phone screenshots, writes the listing and uploads everything through the Play
Developer API.

Dispatch reuses the GitHub repository and token this server already has for
release imports, so the panel needs no GitHub configuration of its own. The
token must be allowed to write Actions on that repository.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
import time
from typing import Any
from urllib.parse import urlencode, urlsplit, urlunsplit

import httpx
from pydantic import BaseModel

from app.settings import settings

PLAY_TRACKS = ("internal", "alpha", "beta", "production")
PLAY_STATUSES = ("draft", "completed")

#: Play's own limits. Checked here as well as in the panel so a direct API
#: call cannot start a run that fails minutes later inside the workflow.
PLAY_LIMITS = {
    "title": (30, "Title"),
    "short_description": (80, "Short description"),
    "full_description": (4000, "Full description"),
    "release_notes": (500, "Release notes"),
}

#: Replaced in tests to answer instead of GitHub.
github_transport: httpx.AsyncBaseTransport | None = None
oauth_transport: httpx.AsyncBaseTransport | None = None


class PlayError(Exception):
    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class PlayListing(BaseModel):
    """The workflow inputs, named exactly as the workflow declares them."""

    track: str = "internal"
    release_status: str = "draft"
    title: str = ""
    short_description: str = ""
    full_description: str = ""
    release_notes: str = ""
    generate_screenshots: str = "true"


def _repo() -> str:
    return (settings.github_releases_repo or "").strip()


def _workflow() -> str:
    return (settings.github_play_workflow or "").strip() or "play.yml"


def _ref() -> str:
    return (settings.github_play_ref or "").strip() or "main"


def _headers() -> dict[str, str]:
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = (settings.github_token or "").strip()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


def _require_config() -> str:
    repo = _repo()
    if not repo:
        raise PlayError(
            "Publishing to Play is not set up: set GITHUB_RELEASES_REPO "
            "(owner/name) on this server.",
            503,
        )
    if not (settings.github_token or "").strip():
        raise PlayError(
            "Publishing to Play is not set up: set GITHUB_TOKEN on this server "
            "with Actions: write on that repository.",
            503,
        )
    return repo


def _checked(listing: PlayListing) -> dict[str, str]:
    """Normalises and validates the listing, returning GitHub's inputs."""
    track = (listing.track or "").strip().lower()
    if track not in PLAY_TRACKS:
        raise PlayError("Choose the internal, alpha, beta or production track.")
    status = (listing.release_status or "").strip().lower()
    if status not in PLAY_STATUSES:
        raise PlayError("Choose draft or completed as the release status.")

    values: dict[str, str] = {}
    for name, (limit, label) in PLAY_LIMITS.items():
        value = (getattr(listing, name) or "").strip()
        if not value:
            raise PlayError(f"{label} is required.")
        if len(value) > limit:
            raise PlayError(f"{label} is {len(value)} characters; Play allows {limit}.")
        values[name] = value

    screenshots = str(listing.generate_screenshots).strip().lower()
    if screenshots not in ("true", "false"):
        raise PlayError("generate_screenshots must be true or false.")

    return {
        "track": track,
        "release_status": status,
        **values,
        "generate_screenshots": screenshots,
    }


def _github_error(response: httpx.Response, action: str) -> PlayError:
    detail = ""
    try:
        payload = response.json()
        if isinstance(payload, dict):
            detail = str(payload.get("message") or "").strip()
    except ValueError:
        detail = (response.text or "").strip()[:200]

    if response.status_code == 401:
        return PlayError("GitHub rejected GITHUB_TOKEN.", 502)
    if response.status_code == 403:
        return PlayError(
            "GITHUB_TOKEN cannot dispatch workflows; grant it Actions: write "
            "on the repository.",
            502,
        )
    if response.status_code == 404:
        return PlayError(
            f"GitHub could not find {_workflow()} in {_repo()}. Is it on "
            f"{_ref()}?",
            404,
        )
    if response.status_code == 422:
        return PlayError(f"GitHub rejected the workflow inputs. {detail}".strip(), 400)
    suffix = f" {detail}" if detail else ""
    return PlayError(f"GitHub refused the {action} ({response.status_code}).{suffix}", 502)


def status() -> dict[str, Any]:
    """Whether publishing is configured, and where the workflow runs from."""
    return {
        "configured": bool(_repo() and (settings.github_token or "").strip()),
        "repo": _repo(),
        "workflow": _workflow(),
        "ref": _ref(),
    }


def _oauth_settings() -> tuple[str, str, str, str, str]:
    client_id = settings.google_play_oauth_client_id.strip()
    client_secret = settings.google_play_oauth_client_secret.strip()
    redirect_uri = settings.google_play_oauth_redirect_uri.strip()
    return_url = settings.google_play_oauth_return_url.strip()
    state_secret = settings.google_play_oauth_state_secret.strip()
    if not all((client_id, client_secret, redirect_uri, return_url, state_secret)):
        raise PlayError(
            "Google Play linking is not configured. Set GOOGLE_PLAY_OAUTH_CLIENT_ID, "
            "GOOGLE_PLAY_OAUTH_CLIENT_SECRET, GOOGLE_PLAY_OAUTH_REDIRECT_URI, "
            "GOOGLE_PLAY_OAUTH_RETURN_URL and GOOGLE_PLAY_OAUTH_STATE_SECRET "
            "on the licensing server.",
            503,
        )
    if len(state_secret.encode("utf-8")) < 32:
        raise PlayError("GOOGLE_PLAY_OAUTH_STATE_SECRET must be at least 32 bytes.", 503)
    for label, value in (("callback URI", redirect_uri), ("return URL", return_url)):
        parsed = urlsplit(value)
        local_http = parsed.scheme == "http" and parsed.hostname in ("localhost", "127.0.0.1")
        if (
            parsed.scheme != "https" and not local_http
        ) or not parsed.hostname or parsed.username or parsed.password:
            raise PlayError(f"The Google Play OAuth {label} must use HTTPS.", 503)
    return client_id, client_secret, redirect_uri, return_url, state_secret


def _encode_state(payload: dict[str, Any], secret: str) -> str:
    encoded = base64.urlsafe_b64encode(
        json.dumps(payload, separators=(",", ":"), sort_keys=True).encode("utf-8")
    ).rstrip(b"=").decode("ascii")
    signature = hmac.new(secret.encode("utf-8"), encoded.encode("ascii"), hashlib.sha256)
    signed = base64.urlsafe_b64encode(signature.digest()).rstrip(b"=").decode("ascii")
    return f"{encoded}.{signed}"


def _valid_state(state: str, secret: str) -> bool:
    try:
        encoded, supplied = state.split(".", 1)
        expected = hmac.new(secret.encode("utf-8"), encoded.encode("ascii"), hashlib.sha256)
        expected_text = base64.urlsafe_b64encode(expected.digest()).rstrip(b"=").decode("ascii")
        if not hmac.compare_digest(supplied, expected_text):
            return False
        raw = base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4))
        payload = json.loads(raw)
        issued = int(payload["iat"])
        return (
            isinstance(payload.get("nonce"), str)
            and len(payload["nonce"]) >= 32
            and 0 <= time.time() - issued <= 600
        )
    except (ValueError, KeyError, TypeError, json.JSONDecodeError):
        return False


def oauth_start_url() -> str:
    """Builds the short-lived Google consent URL for a panel operator."""
    _require_config()
    client_id, _client_secret, redirect_uri, _return_url, state_secret = _oauth_settings()
    state = _encode_state(
        {"iat": int(time.time()), "nonce": secrets.token_urlsafe(32)},
        state_secret,
    )
    return "https://accounts.google.com/o/oauth2/v2/auth?" + urlencode(
        {
            "client_id": client_id,
            "redirect_uri": redirect_uri,
            "response_type": "code",
            "scope": "https://www.googleapis.com/auth/androidpublisher",
            "access_type": "offline",
            "prompt": "consent",
            "include_granted_scopes": "true",
            "state": state,
        }
    )


def verify_oauth_state(state: str) -> bool:
    """Checks the signature and expiry on a Google callback's state value."""
    *_oauth, state_secret = _oauth_settings()
    return _valid_state(state, state_secret)


def oauth_result_url(result: str) -> str:
    """Returns the fixed panel URL with a non-sensitive connection result."""
    from urllib.parse import parse_qsl

    _client_id, _client_secret, _redirect_uri, return_url, _state_secret = _oauth_settings()
    parsed = urlsplit(return_url)
    query = dict(parse_qsl(parsed.query, keep_blank_values=True))
    query["google"] = result
    return urlunsplit((parsed.scheme, parsed.netloc, parsed.path, urlencode(query), ""))


async def finish_oauth(code: str, state: str) -> None:
    """Exchanges Google's one-use authorization code and saves its refresh token."""
    from app import play_credentials

    _require_config()
    client_id, client_secret, redirect_uri, _return_url, state_secret = _oauth_settings()
    if not code or len(code) > 4096 or not _valid_state(state, state_secret):
        raise PlayError("The Google Play authorization expired or could not be verified.", 400)

    try:
        async with httpx.AsyncClient(timeout=30, transport=oauth_transport) as client:
            response = await client.post(
                "https://oauth2.googleapis.com/token",
                data={
                    "code": code,
                    "client_id": client_id,
                    "client_secret": client_secret,
                    "redirect_uri": redirect_uri,
                    "grant_type": "authorization_code",
                },
                headers={"Accept": "application/json"},
            )
    except httpx.RequestError as exc:
        raise PlayError(
            "Could not reach Google to finish the Play account connection.", 502
        ) from exc
    if response.status_code >= 400:
        raise PlayError("Google rejected the Play account authorization.", 400)

    try:
        payload = response.json()
    except ValueError as exc:
        raise PlayError("Google returned an invalid OAuth response.", 502) from exc
    if not isinstance(payload, dict):
        raise PlayError("Google returned an invalid OAuth response.", 502)
    scopes = set(str(payload.get("scope") or "").split())
    refresh_token = str(payload.get("refresh_token") or "").strip()
    if "https://www.googleapis.com/auth/androidpublisher" not in scopes:
        raise PlayError("Google did not grant the Android Publisher permission.", 400)
    if not refresh_token:
        raise PlayError(
            "Google returned no refresh token. Revoke this app's access in your Google Account "
            "and connect again.",
            400,
        )

    credentials = json.dumps(
        {
            "client_id": client_id,
            "client_secret": client_secret,
            "refresh_token": refresh_token,
        },
        separators=(",", ":"),
    )
    await play_credentials.save_credentials({"oauth_credentials_json": credentials})


async def dispatch_publish(listing: PlayListing) -> dict[str, str]:
    """Starts the Play workflow with this listing, on the server's token."""
    repo = _require_config()
    inputs = _checked(listing)
    workflow = _workflow()
    ref = _ref()
    url = f"https://api.github.com/repos/{repo}/actions/workflows/{workflow}/dispatches"

    async with httpx.AsyncClient(
        timeout=30, transport=github_transport
    ) as client:
        response = await client.post(
            url, headers=_headers(), json={"ref": ref, "inputs": inputs}
        )
    if response.status_code >= 400:
        raise _github_error(response, "dispatch")

    # Returning the workflow page gives the operator a link without a second
    # request that could race the run onto the queue.
    return {
        "workflow": workflow,
        "ref": ref,
        "url": f"https://github.com/{repo}/actions/workflows/{workflow}",
    }


def _run(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": item.get("id"),
        "runNumber": item.get("run_number"),
        "status": item.get("status"),
        "conclusion": item.get("conclusion"),
        "event": item.get("event"),
        "branch": item.get("head_branch"),
        "title": item.get("display_title"),
        "createdAt": item.get("created_at"),
        "updatedAt": item.get("updated_at"),
        "url": item.get("html_url"),
    }


async def list_runs(limit: int = 10) -> dict[str, Any]:
    """The last few Play runs, newest first."""
    repo = _require_config()
    workflow = _workflow()
    per_page = max(1, min(limit, 30))
    url = (
        f"https://api.github.com/repos/{repo}/actions/workflows/"
        f"{workflow}/runs?per_page={per_page}"
    )

    async with httpx.AsyncClient(
        timeout=30, transport=github_transport
    ) as client:
        response = await client.get(url, headers=_headers())
    if response.status_code >= 400:
        raise _github_error(response, "run list")

    payload = response.json()
    runs = payload.get("workflow_runs", []) if isinstance(payload, dict) else []
    return {
        "configured": True,
        "repo": repo,
        "workflow": workflow,
        "ref": _ref(),
        "runs": [_run(item) for item in runs],
    }


__all__ = [
    "PLAY_LIMITS",
    "PLAY_STATUSES",
    "PLAY_TRACKS",
    "PlayError",
    "PlayListing",
    "dispatch_publish",
    "finish_oauth",
    "github_transport",
    "list_runs",
    "oauth_start_url",
    "oauth_result_url",
    "oauth_transport",
    "status",
    "verify_oauth_state",
]
