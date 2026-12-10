from __future__ import annotations

import importlib.util
import json
from pathlib import Path
from urllib.parse import parse_qs


SCRIPT = Path(__file__).resolve().parents[2] / "tools" / "publish_play_oauth.py"
SPEC = importlib.util.spec_from_file_location("publish_play_oauth", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
publisher = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(publisher)


class FakeResponse:
    def __init__(self, content: bytes):
        self.content = content

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return None

    def read(self) -> bytes:
        return self.content


def test_oauth_publisher_refreshes_token_and_publishes_edit(tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv(
        "PLAY_OAUTH_FILE",
        str(tmp_path / "credentials.json"),
    )
    (tmp_path / "credentials.json").write_text(
        json.dumps(
            {
                "client_id": "client-id",
                "client_secret": "client-secret",
                "refresh_token": "refresh-token",
            }
        ),
        encoding="utf-8",
    )
    bundle = tmp_path / "build/app/outputs/bundle/release/app-release.aab"
    bundle.parent.mkdir(parents=True)
    bundle.write_bytes(b"test-aab")
    metadata = tmp_path / "fastlane/metadata/android/en-US"
    (metadata / "changelogs").mkdir(parents=True)
    (metadata / "images/phoneScreenshots").mkdir(parents=True)
    (metadata / "title.txt").write_text("Kontaa", encoding="utf-8")
    (metadata / "short_description.txt").write_text("Stock management", encoding="utf-8")
    (metadata / "full_description.txt").write_text("Description", encoding="utf-8")
    (metadata / "changelogs/default.txt").write_text("Fixes", encoding="utf-8")
    (metadata / "images/phoneScreenshots/one.png").write_bytes(b"png")
    monkeypatch.setenv("APP_BUILD_NUMBER", "123")
    monkeypatch.setenv("APP_VERSION_NAME", "1.2.3")
    monkeypatch.setenv("PLAY_TRACK", "internal")
    monkeypatch.setenv("PLAY_RELEASE_STATUS", "draft")
    monkeypatch.setenv("GENERATE_SCREENSHOTS", "true")

    seen = []

    def fake_urlopen(request, timeout):
        seen.append(request)
        if request.full_url == publisher.TOKEN_URL:
            response = {"access_token": "access-token"}
        elif request.full_url.endswith("/edits"):
            response = {"id": "edit-1"}
        else:
            response = {}
        return FakeResponse(json.dumps(response).encode())

    monkeypatch.setattr(publisher, "urlopen", fake_urlopen)
    publisher.main()

    urls = [request.full_url for request in seen]
    assert urls[0] == publisher.TOKEN_URL
    assert any("/upload/androidpublisher/v3/applications/" in url for url in urls)
    assert any("/tracks/internal" in url for url in urls)
    assert any("phoneScreenshots:deleteall" in url for url in urls)
    assert urls[-1].endswith("/edits/edit-1:commit")
    refresh = parse_qs(seen[0].data.decode())
    assert refresh["refresh_token"] == ["refresh-token"]
    track = next(request for request in seen if "/tracks/internal" in request.full_url)
    assert json.loads(track.data)["releases"][0]["versionCodes"] == ["123"]
    assert capsys.readouterr().out == "Published build 123 to the internal track.\n"
