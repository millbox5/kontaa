"""Feedback requests the admin panel pops up inside the app, and the answers.

A request asks one question, written in as many languages as the operator
likes (the app shows the one matching the computer):

* ``rating`` — one to five stars;
* ``choice`` — pick one of two to eight options;
* ``yesno``  — yes or no;
* ``text``   — a free answer.

Any kind can also take a comment. A request can be aimed at one school,
scheduled, paused, and asked again (a new *round*): the app shows each round
once per person, so "Ask again" reaches people who already answered.

Answers are kept per person and computer and round; answering twice replaces
the first answer. Stored in the same SQLite file as the rest of the app
content (``app.app_content``).
"""

from __future__ import annotations

import json
import secrets
import sqlite3
from datetime import datetime
from typing import Any

from app.app_content import (
    MAX_LANGUAGES,
    ContentError,
    _LANG,
    _clip,
    _db,
    _iso,
    _now,
    _parse_moment,
)

KINDS = ("rating", "choice", "yesno", "text")
MAX_OPTIONS = 8
TITLE_MAX = 140
BODY_MAX = 800
OPTION_MAX = 80
COMMENT_MAX = 1000
MESSAGE_MAX = 4000


# --------------------------------------------------------------------------- #
# Requests
# --------------------------------------------------------------------------- #


def _clean_translations(raw: Any, kind: str) -> dict[str, dict[str, Any]]:
    if not isinstance(raw, dict) or not raw:
        raise ContentError(400, "Write the question in at least one language.")
    if len(raw) > MAX_LANGUAGES:
        raise ContentError(400, f"Up to {MAX_LANGUAGES} languages per feedback request.")
    clean: dict[str, dict[str, Any]] = {}
    for code, text in raw.items():
        lang = str(code).strip()
        if not _LANG.match(lang):
            raise ContentError(400, f"“{lang}” is not a language code such as en, rw, fr or sw.")
        text = text if isinstance(text, dict) else {}
        title = _clip(text.get("title"), TITLE_MAX)
        body = _clip(text.get("body"), BODY_MAX)
        options = text.get("options") if kind == "choice" else None
        cleaned_options = (
            [_clip(o, OPTION_MAX) for o in options if _clip(o, OPTION_MAX)][:MAX_OPTIONS]
            if isinstance(options, list)
            else []
        )
        if not title and not body:
            continue
        entry: dict[str, Any] = {"title": title, "body": body}
        if kind == "choice":
            entry["options"] = cleaned_options
        clean[lang.lower()] = entry
    if not clean:
        raise ContentError(400, "Write the question in at least one language.")
    return clean


def _values(body: dict[str, Any]) -> dict[str, Any]:
    kind = str(body.get("kind") or "rating")
    if kind not in KINDS:
        raise ContentError(400, "The question type must be rating, choice, yesno or text.")
    translations = _clean_translations(body.get("translations"), kind)
    default = str(body.get("defaultLanguage") or "").strip().lower()
    if default not in translations:
        default = next(iter(translations))
    if kind == "choice":
        # Every language shows the same options in the same order, so answers
        # are counted by position. Missing ones borrow the default language's.
        base = translations[default].get("options") or []
        if len(base) < 2:
            raise ContentError(400, "A choice question needs at least two options.")
        for entry in translations.values():
            mine = entry.get("options") or []
            entry["options"] = [mine[i] if i < len(mine) and mine[i] else base[i] for i in range(len(base))]
    starts = _parse_moment(body.get("startsAt"), "The start")
    ends = _parse_moment(body.get("endsAt"), "The end")
    if starts and ends and ends <= starts:
        raise ContentError(400, "The end must be after the start.")
    school_code = _clip(body.get("schoolCode"), 64)
    target_user_id = _clip(body.get("targetUserId"), 64)
    if target_user_id and not school_code:
        raise ContentError(400, "A school is required for individual feedback.")
    return {
        "kind": kind,
        "translations": json.dumps(translations, ensure_ascii=False),
        "default_language": default,
        "school_code": school_code,
        "target_user_id": target_user_id,
        "allow_comment": int(body.get("allowComment", True) is not False),
        "active": int(body.get("active", True) is not False),
        "starts_at": starts,
        "ends_at": ends,
    }


def _state(row: sqlite3.Row) -> str:
    now = _now()
    if not row["active"]:
        return "paused"
    if row["ends_at"] and datetime.fromisoformat(row["ends_at"].replace("Z", "+00:00")) <= now:
        return "ended"
    if row["starts_at"] and datetime.fromisoformat(row["starts_at"].replace("Z", "+00:00")) > now:
        return "scheduled"
    return "live"


def _survey_json(row: sqlite3.Row, answers: int = 0) -> dict[str, Any]:
    return {
        "id": row["id"],
        "kind": row["kind"],
        "translations": json.loads(row["translations"]),
        "defaultLanguage": row["default_language"],
        "schoolCode": row["school_code"],
        "targetUserId": row["target_user_id"],
        "allowComment": bool(row["allow_comment"]),
        "active": bool(row["active"]),
        "round": row["round"],
        "startsAt": row["starts_at"],
        "endsAt": row["ends_at"],
        "createdAt": row["created_at"],
        "updatedAt": row["updated_at"],
        "createdBy": row["created_by"],
        "state": _state(row),
        "answers": answers,
    }


def _answer_counts(conn: sqlite3.Connection) -> dict[tuple[str, int], int]:
    rows = conn.execute(
        "SELECT survey_id, round, COUNT(*) AS n FROM survey_responses GROUP BY survey_id, round"
    ).fetchall()
    return {(r["survey_id"], r["round"]): r["n"] for r in rows}


def _get(conn: sqlite3.Connection, survey_id: str) -> sqlite3.Row:
    row = conn.execute("SELECT * FROM surveys WHERE id = ?", (survey_id,)).fetchone()
    if row is None:
        raise ContentError(404, "That feedback request does not exist.")
    return row


def create_survey(body: dict[str, Any], actor: str = "") -> dict[str, Any]:
    values = _values(body)
    stamp = _iso(_now())
    survey_id = secrets.token_hex(8)
    with _db() as conn:
        conn.execute(
            "INSERT INTO surveys (id, kind, translations, default_language, school_code, target_user_id, allow_comment, "
            "active, round, starts_at, ends_at, created_at, updated_at, created_by) VALUES (:id, :kind, "
            ":translations, :default_language, :school_code, :target_user_id, :allow_comment, :active, 1, :starts_at, "
            ":ends_at, :stamp, :stamp, :actor)",
            {**values, "id": survey_id, "stamp": stamp, "actor": _clip(actor, 191)},
        )
        row = _get(conn, survey_id)
    return _survey_json(row)


def update_survey(survey_id: str, body: dict[str, Any]) -> dict[str, Any]:
    with _db() as conn:
        current = _survey_json(_get(conn, survey_id))
        if "kind" in body and body["kind"] != current["kind"] and current["answers"]:
            raise ContentError(409, "People have already answered; create a new request to change the type.")
        values = _values({**current, **body})
        conn.execute(
            "UPDATE surveys SET kind = :kind, translations = :translations, "
            "default_language = :default_language, school_code = :school_code, "
            "target_user_id = :target_user_id, "
            "allow_comment = :allow_comment, active = :active, starts_at = :starts_at, "
            "ends_at = :ends_at, updated_at = :stamp WHERE id = :id",
            {**values, "id": survey_id, "stamp": _iso(_now())},
        )
        row = _get(conn, survey_id)
        count = _answer_counts(conn).get((survey_id, row["round"]), 0)
    return _survey_json(row, count)


def ask_again(survey_id: str) -> dict[str, Any]:
    """Starts a new round: everyone sees the popup again, answered or not."""
    with _db() as conn:
        _get(conn, survey_id)
        conn.execute(
            "UPDATE surveys SET round = round + 1, active = 1, updated_at = ? WHERE id = ?",
            (_iso(_now()), survey_id),
        )
        row = _get(conn, survey_id)
    return _survey_json(row)


def delete_survey(survey_id: str) -> None:
    with _db() as conn:
        deleted = conn.execute("DELETE FROM surveys WHERE id = ?", (survey_id,)).rowcount
        conn.execute("DELETE FROM survey_responses WHERE survey_id = ?", (survey_id,))
    if not deleted:
        raise ContentError(404, "That feedback request does not exist.")


def list_surveys() -> list[dict[str, Any]]:
    with _db() as conn:
        rows = conn.execute("SELECT * FROM surveys ORDER BY created_at DESC LIMIT 200").fetchall()
        counts = _answer_counts(conn)
    return [_survey_json(row, counts.get((row["id"], row["round"]), 0)) for row in rows]


def live_surveys(school_code: str = "", user_id: str = "") -> list[dict[str, Any]]:
    """What one installation should ask now, newest first."""
    school = school_code.strip().lower()
    out = []
    for item in list_surveys():
        if item["state"] != "live":
            continue
        target = item["schoolCode"].strip().lower()
        if target and target != school:
            continue
        target_user = item["targetUserId"]
        if target_user and target_user != user_id:
            continue
        out.append(
            {
                key: item[key]
                for key in ("id", "kind", "translations", "defaultLanguage", "allowComment", "round")
            }
        )
    return out


# --------------------------------------------------------------------------- #
# Answers
# --------------------------------------------------------------------------- #


def record_answer(survey_id: str, body: dict[str, Any], who: dict[str, str]) -> dict[str, Any]:
    """Stores (or replaces) one person's answer to the live round."""
    with _db() as conn:
        row = _get(conn, survey_id)
        if _state(row) != "live":
            raise ContentError(410, "This feedback request is closed.")
        if row["target_user_id"] and who.get("userId") != row["target_user_id"]:
            raise ContentError(403, "This feedback request was sent to someone else.")
        kind = row["kind"]
        translations = json.loads(row["translations"])
        raw = body.get("value")
        value: int | None
        if kind == "text":
            value = None
        else:
            try:
                value = int(raw)
            except (TypeError, ValueError) as exc:
                raise ContentError(400, "Choose an answer.") from exc
            options = len(translations[row["default_language"]].get("options") or [])
            valid = {
                "rating": 1 <= value <= 5,
                "yesno": value in (0, 1),
                "choice": 0 <= value < options,
            }[kind]
            if not valid:
                raise ContentError(400, "That answer is not one of the choices.")
        comment = _clip(body.get("comment"), COMMENT_MAX) if (row["allow_comment"] or kind == "text") else ""
        if kind == "text" and not comment:
            raise ContentError(400, "Write an answer first.")
        install_id = _clip(body.get("installId"), 64)
        user_id = _clip(who.get("userId") or body.get("userId"), 64)
        if not install_id and not user_id:
            raise ContentError(400, "The answer is missing who sent it.")
        params = {
            "id": secrets.token_hex(8),
            "survey_id": survey_id,
            "round": row["round"],
            "school_code": _clip(who.get("schoolCode") or body.get("schoolCode"), 64),
            "install_id": install_id,
            "user_id": user_id,
            "user_name": _clip(who.get("userName") or body.get("userName"), 191),
            "user_email": _clip(who.get("userEmail") or "", 191),
            "language": _clip(body.get("language"), 16),
            "app_version": _clip(body.get("appVersion"), 32),
            "value": value,
            "comment": comment,
            "stamp": _iso(_now()),
        }
        conn.execute(
            "INSERT INTO survey_responses (id, survey_id, round, school_code, install_id, user_id, "
            "user_name, user_email, language, app_version, value, comment, created_at) VALUES (:id, "
            ":survey_id, :round, :school_code, :install_id, :user_id, :user_name, :user_email, "
            ":language, :app_version, :value, :comment, :stamp) "
            "ON CONFLICT (survey_id, round, install_id, user_id) DO UPDATE SET value = excluded.value, "
            "comment = excluded.comment, language = excluded.language, user_name = excluded.user_name, "
            "user_email = excluded.user_email, school_code = excluded.school_code, "
            "app_version = excluded.app_version, created_at = excluded.created_at",
            params,
        )
    return {"ok": True, "round": params["round"]}


def results(survey_id: str, round_number: int | None = None) -> dict[str, Any]:
    """Counts and every answer for one round (the current one by default)."""
    with _db() as conn:
        row = _get(conn, survey_id)
        rounds = [
            r["round"]
            for r in conn.execute(
                "SELECT DISTINCT round FROM survey_responses WHERE survey_id = ? ORDER BY round",
                (survey_id,),
            ).fetchall()
        ]
        wanted = round_number or row["round"]
        answers = conn.execute(
            "SELECT * FROM survey_responses WHERE survey_id = ? AND round = ? ORDER BY created_at DESC",
            (survey_id, wanted),
        ).fetchall()
        counts = _answer_counts(conn)
    survey = _survey_json(row, counts.get((survey_id, row["round"]), 0))
    values = [a["value"] for a in answers if a["value"] is not None]
    summary: dict[str, Any] = {"total": len(answers)}
    kind = row["kind"]
    if kind == "rating":
        summary["average"] = round(sum(values) / len(values), 2) if values else None
        summary["counts"] = [values.count(n) for n in range(1, 6)]
    elif kind == "yesno":
        summary["counts"] = [values.count(1), values.count(0)]
    elif kind == "choice":
        options = survey["translations"][survey["defaultLanguage"]].get("options") or []
        summary["counts"] = [values.count(i) for i in range(len(options))]
    return {
        "survey": survey,
        "round": wanted,
        "rounds": sorted(set(rounds) | {row["round"]}),
        "summary": summary,
        "answers": [
            {
                "id": a["id"],
                "schoolCode": a["school_code"],
                "userName": a["user_name"],
                "userEmail": a["user_email"],
                "language": a["language"],
                "appVersion": a["app_version"],
                "value": a["value"],
                "comment": a["comment"],
                "createdAt": a["created_at"],
            }
            for a in answers[:1000]
        ],
    }


def submit_message(body: dict[str, Any], who: dict[str, str]) -> dict[str, Any]:
    message = _clip(body.get("message"), MESSAGE_MAX)
    if not message:
        raise ContentError(400, "Write your feedback first.")
    install_id = _clip(body.get("installId"), 64)
    user_id = _clip(who.get("userId") or body.get("userId"), 64)
    if not install_id and not user_id:
        raise ContentError(400, "Your feedback is missing who sent it.")

    feedback_id = secrets.token_hex(8)
    created_at = _iso(_now())
    with _db() as conn:
        conn.execute(
            "INSERT INTO feedback_messages (id, school_code, install_id, user_id, user_name, "
            "user_email, app_version, message, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                feedback_id,
                _clip(who.get("schoolCode") or body.get("schoolCode"), 64),
                install_id,
                user_id,
                _clip(who.get("userName") or body.get("userName"), 191),
                _clip(who.get("userEmail"), 191),
                _clip(body.get("appVersion"), 32),
                message,
                created_at,
            ),
        )
    return {"ok": True, "id": feedback_id}


def list_messages(limit: int = 200) -> list[dict[str, Any]]:
    with _db() as conn:
        rows = conn.execute(
            "SELECT id, school_code, user_name, user_email, app_version, message, created_at "
            "FROM feedback_messages ORDER BY created_at DESC LIMIT ?",
            (max(1, min(limit, 500)),),
        ).fetchall()
    return [
        {
            "id": row["id"],
            "schoolCode": row["school_code"],
            "userName": row["user_name"],
            "userEmail": row["user_email"],
            "appVersion": row["app_version"],
            "message": row["message"],
            "createdAt": row["created_at"],
        }
        for row in rows
    ]
