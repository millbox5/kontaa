"""Feedback popups pushed from the admin panel, and the answers."""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.settings import settings

ADMIN = {"X-Admin-Token": "feedback-test-token", "X-Admin-Actor": "ops@kontaa.test"}


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "content_dir", str(tmp_path / "content"))
    monkeypatch.setattr(settings, "licence_admin_token", ADMIN["X-Admin-Token"])
    import app.main as m

    return TestClient(m.app)


def ask(client, **body):
    payload = {
        "kind": "rating",
        "translations": {"en": {"title": "How is Kontaa?", "body": "Tell us."}},
        **body,
    }
    return client.post("/api/v1/admin/content/surveys", json=payload, headers=ADMIN)


def answer(client, survey_id, **body):
    payload = {"installId": "inst-1", "userId": "u1", "userName": "Bursar", "schoolCode": "GSK", **body}
    return client.post(f"/api/v1/app/feedback/{survey_id}", json=payload)


def test_rating_round_trip_and_results(client):
    survey = ask(client).json()
    assert survey["state"] == "live" and survey["round"] == 1

    live = client.get("/api/v1/app/content", params={"school": "GSK"}).json()["surveys"]
    assert [s["id"] for s in live] == [survey["id"]]
    assert set(live[0]) == {"id", "kind", "translations", "defaultLanguage", "allowComment", "round"}

    assert answer(client, survey["id"], value=4, comment="Good").status_code == 200
    assert answer(client, survey["id"], value=5, installId="inst-2", userId="u2").status_code == 200
    # Answering again replaces the first answer.
    assert answer(client, survey["id"], value=2, comment="Changed my mind").status_code == 200

    results = client.get(f"/api/v1/admin/content/surveys/{survey['id']}/results", headers=ADMIN).json()
    assert results["summary"]["total"] == 2
    assert results["summary"]["average"] == 3.5
    assert results["summary"]["counts"] == [0, 1, 0, 0, 1]
    assert {a["comment"] for a in results["answers"]} == {"Changed my mind", ""}

    overview = client.get("/api/v1/admin/content", headers=ADMIN).json()
    assert overview["surveys"][0]["answers"] == 2


def test_choice_options_are_shared_across_languages(client):
    survey = ask(
        client,
        kind="choice",
        translations={
            "en": {"title": "Which next?", "options": ["Reports", "Mobile app", "Barcodes"]},
            "rw": {"title": "Ikihe gikurikira?", "options": ["Raporo"]},
        },
        defaultLanguage="en",
    ).json()
    assert survey["translations"]["rw"]["options"] == ["Raporo", "Mobile app", "Barcodes"]
    assert answer(client, survey["id"], value=3).status_code == 400
    assert answer(client, survey["id"], value=1).status_code == 200
    results = client.get(f"/api/v1/admin/content/surveys/{survey['id']}/results", headers=ADMIN).json()
    assert results["summary"]["counts"] == [0, 1, 0]

    assert ask(client, kind="choice", translations={"en": {"title": "x", "options": ["only"]}}).status_code == 400


def test_text_and_yesno_validation(client):
    text = ask(client, kind="text").json()
    assert answer(client, text["id"], comment="").status_code == 400
    assert answer(client, text["id"], comment="Please add Excel export").status_code == 200

    yes = ask(client, kind="yesno", allowComment=False).json()
    assert answer(client, yes["id"], value=2).status_code == 400
    assert answer(client, yes["id"], value=1, comment="ignored").status_code == 200
    results = client.get(f"/api/v1/admin/content/surveys/{yes['id']}/results", headers=ADMIN).json()
    assert results["summary"]["counts"] == [1, 0]
    assert results["answers"][0]["comment"] == ""


def test_targeting_pause_and_ask_again(client):
    survey = ask(client, schoolCode="GSK").json()
    assert client.get("/api/v1/app/content", params={"school": "OTHER"}).json()["surveys"] == []

    client.put(f"/api/v1/admin/content/surveys/{survey['id']}", json={"active": False}, headers=ADMIN)
    assert client.get("/api/v1/app/content", params={"school": "GSK"}).json()["surveys"] == []
    assert answer(client, survey["id"], value=3).status_code == 410

    again = client.post(f"/api/v1/admin/content/surveys/{survey['id']}/ask-again", headers=ADMIN).json()
    assert again["round"] == 2 and again["state"] == "live"
    assert answer(client, survey["id"], value=3).status_code == 200
    results = client.get(
        f"/api/v1/admin/content/surveys/{survey['id']}/results", params={"round": 1}, headers=ADMIN
    ).json()
    assert results["round"] == 1 and results["summary"]["total"] == 0
    assert results["rounds"] == [2]

    assert client.delete(f"/api/v1/admin/content/surveys/{survey['id']}", headers=ADMIN).json() == {"deleted": True}
    assert answer(client, survey["id"], value=3).status_code == 404


def test_admin_routes_need_the_token(client):
    assert client.post("/api/v1/admin/content/surveys", json={}).status_code == 401
