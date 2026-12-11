#!/usr/bin/env python3
"""Publish the Android app through Google Play using a user OAuth refresh token."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlencode
from urllib.request import Request, urlopen


API_ROOT = "https://androidpublisher.googleapis.com/androidpublisher/v3"
TOKEN_URL = "https://oauth2.googleapis.com/token"
PACKAGE_NAME = "com.kontaa.app"
LANGUAGE = "en-US"


def fail(message: str) -> None:
    raise RuntimeError(message)


def json_request(method: str, url: str, token: str, body: dict | None = None) -> dict:
    # DELETE requests must not carry a body; for other methods None means no body.
    send_body = body is not None and method != "DELETE"
    data = json.dumps(body).encode("utf-8") if send_body else None
    headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    return request(method, url, headers, data)


def request(method: str, url: str, headers: dict[str, str], data: bytes | None) -> dict:
    # Strip the auth header from the logged URL for safety.
    short_url = url.split("?")[0].replace(API_ROOT, "…play/v3")
    try:
        with urlopen(Request(url, data=data, headers=headers, method=method), timeout=300) as response:
            content = response.read()
    except HTTPError as exc:
        body = ""
        try:
            body = exc.read().decode("utf-8", errors="replace")
            parsed = json.loads(body)
            # Play API wraps errors in {"error": {"message": "…", "status": "…"}}
            inner = parsed.get("error") or parsed
            body = inner.get("message") or body
        except Exception:
            pass
        fail(f"Google Play API request failed ({exc.code}) on {method} {short_url}: {body}")
    except URLError as exc:
        fail(f"Could not reach Google Play: {exc.reason}.")
    if not content:
        return {}
    try:
        return json.loads(content)
    except (UnicodeDecodeError, json.JSONDecodeError):
        return {}


def access_token(credentials: dict[str, str]) -> str:
    form = urlencode(
        {
            "client_id": credentials["client_id"],
            "client_secret": credentials["client_secret"],
            "refresh_token": credentials["refresh_token"],
            "grant_type": "refresh_token",
        }
    ).encode("ascii")
    response = request(
        "POST",
        TOKEN_URL,
        {"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"},
        form,
    )
    token = str(response.get("access_token") or "")
    if not token:
        fail("Google did not return an access token; reconnect the Play account.")
    return token


def media_request(method: str, url: str, token: str, content_type: str, data: bytes) -> dict:
    upload_url = url.replace(
        "https://androidpublisher.googleapis.com/androidpublisher/v3/",
        "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/",
        1,
    )
    if "uploadType=" not in upload_url:
        upload_url += ("&" if "?" in upload_url else "?") + "uploadType=media"
    return request(
        method,
        upload_url,
        {
            "Authorization": f"Bearer {token}",
            "Accept": "application/json",
            "Content-Type": content_type,
        },
        data,
    )


def main() -> None:
    credentials_path = Path(os.environ["PLAY_OAUTH_FILE"])
    credentials = json.loads(credentials_path.read_text(encoding="utf-8"))
    for key in ("client_id", "client_secret", "refresh_token"):
        if not str(credentials.get(key) or "").strip():
            fail(f"OAuth credentials are missing {key}.")
    token = access_token(credentials)

    app = quote(PACKAGE_NAME, safe="")
    edit_url = f"{API_ROOT}/applications/{app}/edits"
    edit_resp = json_request("POST", edit_url, token)
    edit_id = str(edit_resp.get("id") or "")
    if not edit_id:
        fail(
            f"Google Play did not return an edit ID for {PACKAGE_NAME}. "
            "Make sure the app exists in Play Console and has had at least one "
            "manual upload, and that the connected Google account has the "
            "'Release to production, exclude devices, and use app signing by Google Play' "
            "permission (or Admin) in Play Console."
        )
    edit = f"{edit_url}/{quote(edit_id, safe='')}"

    bundle_path = Path("build/app/outputs/bundle/release/app-release.aab")
    if not bundle_path.is_file():
        fail(f"App bundle not found: {bundle_path}.")
    bundle_resp = media_request(
        "POST",
        f"{edit}/bundles",
        token,
        "application/octet-stream",
        bundle_path.read_bytes(),
    )
    if not bundle_resp.get("versionCode"):
        fail(f"Bundle upload did not return a version code: {bundle_resp}")

    metadata = Path("fastlane/metadata/android") / LANGUAGE
    listing = {
        "language": LANGUAGE,
        "title": (metadata / "title.txt").read_text(encoding="utf-8").strip(),
        "shortDescription": (metadata / "short_description.txt").read_text(encoding="utf-8").strip(),
        "fullDescription": (metadata / "full_description.txt").read_text(encoding="utf-8").strip(),
    }
    if not all(listing[key] for key in ("title", "shortDescription", "fullDescription")):
        fail("The Play listing has an empty required field.")
    json_request(
        "PUT",
        f"{edit}/listings/{LANGUAGE}",
        token,
        listing,
    )

    notes_file = metadata / "changelogs" / "default.txt"
    release_notes = notes_file.read_text(encoding="utf-8").strip()
    build_number = os.environ.get("APP_BUILD_NUMBER", "").strip()
    if not build_number.isdigit():
        fail("APP_BUILD_NUMBER must be set to the app's numeric version code.")
    track = os.environ.get("PLAY_TRACK", "internal").strip()
    release_status = os.environ.get("PLAY_RELEASE_STATUS", "draft").strip()
    if release_status not in ("draft", "completed"):
        fail("PLAY_RELEASE_STATUS must be draft or completed.")
    release = {
        "releases": [
            {
                "name": os.environ.get("APP_VERSION_NAME", build_number),
                "versionCodes": [build_number],
                "status": release_status,
                "releaseNotes": [{"language": LANGUAGE, "text": release_notes}],
            }
        ]
    }
    json_request("PUT", f"{edit}/tracks/{quote(track, safe='')}", token, release)

    screenshot_dir = metadata / "images" / "phoneScreenshots"
    screenshots = sorted(screenshot_dir.glob("*.png")) if screenshot_dir.is_dir() else []
    if screenshots:
        image_root = f"{edit}/listings/{LANGUAGE}/phoneScreenshots"
        # DELETE on the collection removes all existing images (Play API v3).
        json_request("DELETE", image_root, token)
        for image in screenshots:
            media_request("POST", image_root, token, "image/png", image.read_bytes())

    json_request("POST", f"{edit}:commit", token, {})
    print(f"Published build {build_number} to the {track} track.")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError, RuntimeError) as exc:
        print(f"Play publishing failed: {exc}", file=sys.stderr)
        sys.exit(1)
