"""Username/password sign-in on the Python backend.

Serves the exact routes the Flutter app used against PocketBase, so cutover is
only a base-URL change on the client:

* ``POST /api/collections/users/auth-with-password`` — sign in, returns
  ``{token, record}``.
* ``POST /api/collections/users/auth-refresh`` — extend a session.
* ``POST /api/rssms/account-exists`` — the two-bit "do you know me?" probe.
* ``POST /api/rssms/school-signup`` — create a school and its first admin.
* ``POST /api/v1/auth/password`` — choose a password with an emailed code.
* ``POST /api/v1/me/signature`` — store the signed-in user's signature.
* ``POST /api/v1/school/letterhead`` — the printed letterhead.
* ``GET  /api/v1/auth/me`` — status probe (also reports deactivation).

Passwords are PBKDF2 (see ``services/passwords.py``). Sessions live in
``auth_sessions`` so a restart does not sign everyone out.
"""

from __future__ import annotations

import logging
import re
import secrets
import uuid
from typing import Any

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field

from app import db
from app.services import passwords
from app.services.otp_store import store
from app.sync import auth as sync_auth
from app.sync import engine

log = logging.getLogger("rssms.cloud_auth")
router = APIRouter(tags=["cloud-auth"])

_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

# A school's first administrator gets the full school_admin permission set,
# mirroring lib/domain/rbac/permissions.dart. The roles collection the app
# pushes later fills in the rest; this makes the account usable immediately.
SCHOOL_ADMIN_PERMISSIONS = [
    "dashboard.view",
    "inventory.view", "inventory.create", "inventory.edit", "inventory.delete",
    "stock.view", "stock.create", "stock.edit", "stock.approve",
    "suppliers.view", "suppliers.create", "suppliers.edit", "suppliers.delete",
    "requisitions.view", "requisitions.create", "requisitions.edit",
    "requisitions.approve", "requisitions.fulfil", "requisitions.override",
    "requisitions.bypass",
    "reports.view", "reports.export",
    "users.view", "users.manage", "users.roles", "users.sessions",
    "departments.manage",
    "settings.view", "settings.edit",
    "sync.view", "sync.run", "sync.resolve",
    "licence.view", "licence.activate",
    "audit.view",
]


class SignInBody(BaseModel):
    identity: str = Field(min_length=1, max_length=254)
    password: str = Field(min_length=1, max_length=200)


class AccountExistsBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)


class SignUpBody(BaseModel):
    name: str = Field(min_length=1, max_length=191)
    full_name: str = Field(min_length=1, max_length=191)
    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=8, max_length=72)
    client_id: str = ""


class PasswordBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=4, max_length=10)
    password: str = Field(min_length=8, max_length=72)


def _require_db() -> None:
    if not db.enabled():
        raise HTTPException(status_code=503, detail="Cloud storage is not configured.")


def _permissions_for(row: dict) -> list[str]:
    from app.sync import approvals as ap

    perms = ap.parse_list(row.get("permissions"))
    return [str(p) for p in perms]


def _record_for(conn: Any, row: dict) -> dict[str, Any]:
    """The ``record`` object the app's CloudAccount.fromRecord expects."""
    perms = _permissions_for(row)
    if not perms:
        perms = engine.role_permissions(conn, row.get("role") or "", row.get("school_code") or "")
    deactivated = sync_auth.deactivation_reason(row)
    return {
        "id": row["record_id"],
        "email": row.get("email") or "",
        "full_name": row.get("full_name") or "",
        "name": row.get("full_name") or "",
        "role": row.get("role") or "viewer",
        "school": row.get("school_code") or "",
        "client_id": row.get("record_id") or "",
        "permissions": [str(p) for p in perms],
        "must_change_password": bool(row.get("must_change_password")),
        "status": row.get("status") or "active",
        "verified": bool(row.get("verified")),
        "deactivated": deactivated is not None,
        "deactivatedReason": deactivated or "",
        "deactivatedScope": sync_auth.deactivation_scope(row) or "",
    }


def _issue_session(row: dict) -> str:
    token = secrets.token_urlsafe(32)
    db.create_auth_session(
        token,
        user_id=row["record_id"],
        school_code=row.get("school_code"),
        install_id="",
        expires_at=db.now_utc() + sync_auth.SESSION_TTL,
    )
    return token


def _full_user(conn: Any, record_id: str) -> dict | None:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT u.*, s.deactivated_at AS school_deactivated_at "
            "FROM users u LEFT JOIN schools s ON s.code = u.school_code "
            "WHERE u.record_id = %s LIMIT 1",
            (record_id,),
        )
        return cur.fetchone()


@router.post("/api/collections/users/auth-with-password")
def sign_in(body: SignInBody) -> dict[str, Any]:
    _require_db()
    row = db.find_user_for_auth(body.identity)
    if row is None or not passwords.verify_password(
        body.password, row.get("password_hash"), row.get("password_salt")
    ):
        raise HTTPException(status_code=400, detail="Wrong email/username or password.")
    if (row.get("status") or "active") != "active" or not row.get("is_active"):
        raise HTTPException(status_code=403, detail="This account is not active.")
    if not row.get("school_code"):
        raise HTTPException(status_code=403, detail="This account is not linked to a school.")
    db.touch_last_login(row["record_id"])
    token = _issue_session(row)
    with db.connection() as conn:
        full = _full_user(conn, row["record_id"]) or row
        record = _record_for(conn, full)
    return {"token": token, "record": record}


@router.post("/api/collections/users/auth-refresh")
def auth_refresh(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    _require_db()
    token = sync_auth.token_from_header(authorization)
    session = db.find_auth_session(token) if token else None
    if session is None:
        raise HTTPException(status_code=401, detail="Your session has expired. Sign in again.")
    db.touch_auth_session(token, db.now_utc() + sync_auth.SESSION_TTL)
    with db.connection() as conn:
        full = _full_user(conn, session["user_id"])
        if full is None:
            raise HTTPException(status_code=401, detail="This account is no longer available.")
        record = _record_for(conn, full)
    return {"token": token, "record": record}


@router.post("/api/rssms/account-exists")
def account_exists(body: AccountExistsBody) -> dict[str, bool]:
    _require_db()
    email = body.email.strip().lower()
    if not _EMAIL.match(email):
        raise HTTPException(status_code=400, detail="Enter a valid email address.")
    exists, needs_password = db.account_exists(email)
    return {"exists": exists, "needsPassword": needs_password}


@router.post("/api/rssms/school-signup")
def school_signup(body: SignUpBody) -> dict[str, Any]:
    _require_db()
    email = body.email.strip().lower()
    if not _EMAIL.match(email):
        raise HTTPException(status_code=400, detail="Enter a valid email address.")

    existing, _ = db.account_exists(email)
    if existing:
        raise HTTPException(status_code=400, detail="This email already has an account.")

    # A school code the app can treat as an opaque tenant id. The app pushes its
    # own schools record later (same client_id); this seeds the mirror so the
    # admin can sign in and sync immediately.
    school_code = body.client_id.strip() or f"sch_{uuid.uuid4().hex[:12]}"
    record_id = body.client_id.strip() or str(uuid.uuid4())
    db.upsert_school(school_code, body.name.strip())

    password_hash, salt = passwords.hash_password(body.password)
    now = engine.now_cursor()
    with db.connection() as conn:
        engine._save(
            conn,
            "users",
            {
                "record_id": record_id,
                "install_id": "",
                "school_code": school_code,
                "email": email,
                "username": email,
                "full_name": body.full_name.strip(),
                "role": "school_admin",
                "status": "active",
                "is_active": 1,
                "verified": 1,
                "must_change_password": 0,
                "client_id": record_id,
                "permissions": engine._dumps(SCHOOL_ADMIN_PERMISSIONS),
                "created_at": now.isoformat(),
                "updated_at": now.isoformat(),
                "updated": now,
                "synced_at": now,
            },
        )
    db.set_user_password(record_id, password_hash, salt)
    return {"ok": True, "school": school_code, "id": record_id}


@router.post("/api/v1/auth/password")
def set_password(body: PasswordBody) -> dict[str, Any]:
    """Choose a password after proving the email with an emailed code."""
    _require_db()
    email = body.email.strip().lower()
    if not _EMAIL.match(email):
        raise HTTPException(status_code=400, detail="Enter a valid email address.")
    code = body.code.strip()
    if not re.match(r"^\d{4,10}$", code):
        raise HTTPException(status_code=400, detail="Enter the code from the email.")

    ok, reason = store.verify(email, code)
    if not ok:
        raise HTTPException(status_code=400, detail=reason or "That code is not correct.")

    row = db.find_user_for_auth(email)
    if row is None:
        raise HTTPException(
            status_code=404,
            detail="No account uses this email. Ask your school administrator to add you.",
        )
    if (row.get("status") or "active") not in ("active", ""):
        raise HTTPException(status_code=403, detail="This account has been disabled. Ask an administrator.")

    password_hash, salt = passwords.hash_password(body.password)
    db.set_user_password(row["record_id"], password_hash, salt)
    with db.connection() as conn:
        engine._update(conn, "users", row["record_id"], {"verified": 1})
    return {
        "ok": True,
        "name": row.get("full_name") or "",
        "role": row.get("role") or "viewer",
    }


@router.get("/api/v1/auth/me")
def me(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    """Status probe. Reports deactivation without refusing, for the app's gate."""
    _require_db()
    token = sync_auth.token_from_header(authorization)
    session = db.find_auth_session(token) if token else None
    if session is None:
        return {"authenticated": False}
    with db.connection() as conn:
        full = _full_user(conn, session["user_id"])
        if full is None:
            return {"authenticated": False}
        record = _record_for(conn, full)
    return {
        "authenticated": True,
        "account": record,
        "deactivated": record["deactivated"],
        "deactivatedReason": record["deactivatedReason"],
        "deactivatedScope": record["deactivatedScope"],
    }


@router.post("/api/v1/me/signature")
async def set_signature(request: Request) -> dict[str, Any]:
    _require_db()
    body = await request.json()
    signature = str((body or {}).get("signature") or "")
    if signature:
        if len(signature) > 400_000 or not re.match(r"^[A-Za-z0-9+/]+={0,2}$", signature):
            raise HTTPException(status_code=400, detail="The signature must be a PNG image under 300 KB.")
        if not signature.startswith("iVBORw0KGgo"):
            raise HTTPException(status_code=400, detail="The signature must be a PNG image.")
    with db.connection() as conn:
        try:
            auth, _user = sync_auth.require_active_user(conn, request.headers.get("authorization"))
        except sync_auth.AuthError as exc:
            raise HTTPException(status_code=exc.status, detail=exc.message) from exc
        engine._update(conn, "users", auth["id"], {"signature": signature, "updated": engine.now_cursor()})
    return {"ok": True}


@router.post("/api/v1/school/letterhead")
async def set_letterhead(request: Request) -> dict[str, Any]:
    _require_db()
    body = await request.json()
    body = body if isinstance(body, dict) else {}
    with db.connection() as conn:
        try:
            auth, _user = sync_auth.require_active_user(conn, request.headers.get("authorization"))
        except sync_auth.AuthError as exc:
            raise HTTPException(status_code=exc.status, detail=exc.message) from exc
        if not engine.has_permission(auth, "settings.edit"):
            raise HTTPException(status_code=403, detail="You cannot change the school letterhead.")

        changes: dict[str, Any] = {"updated": engine.now_cursor()}
        if "logo" in body:
            logo = str(body.get("logo") or "")
            if logo and (len(logo) > 1_500_000 or not re.match(r"^[A-Za-z0-9+/]+={0,2}$", logo)):
                raise HTTPException(status_code=400, detail="The logo must be an image under 1 MB.")
            if logo and not (logo.startswith("iVBORw0KGgo") or logo.startswith("/9j/")):
                raise HTTPException(status_code=400, detail="The logo must be a PNG or JPEG image.")
            changes["logo"] = logo
        fields = {"name": 191, "district": 96, "sector": 96, "cell": 96, "village": 96, "phone": 32, "email": 191}
        for key, limit in fields.items():
            if key in body:
                changes[key] = str(body.get(key) or "").strip()[:limit]
        with conn.cursor() as cur:
            sets = ", ".join(f"`{c}` = %s" for c in changes)
            cur.execute(
                f"UPDATE schools SET {sets} WHERE code = %s",
                list(changes.values()) + [auth["school"]],
            )
    return {"ok": True}
