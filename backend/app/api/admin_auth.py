"""MySQL-backed identities, sign-in and team access for the control panel."""

from __future__ import annotations

import hashlib
import hmac
import json
import logging
import re
import secrets
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel, Field

from app import db
from app.services import email_sender, passwords
from app.settings import settings

router = APIRouter(tags=["admin-auth"])
log = logging.getLogger("kontaa.admin.auth")

SESSION_TTL = timedelta(hours=8)
INVITE_TTL = timedelta(days=7)
_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
_PERMISSIONS = (
    ("overview.view", "View overview"),
    ("issues.manage", "Manage support issues"),
    ("licences.manage", "Manage licences"),
    ("plans.manage", "Manage plans"),
    ("payments.manage", "Manage payments"),
    ("schools.manage", "Manage schools"),
    ("accounts.manage", "Manage accounts"),
    ("records.manage", "Manage records"),
    ("devices.manage", "Manage devices"),
    ("releases.manage", "Manage releases"),
    ("fleet.manage", "Manage IT rollout"),
    ("content.manage", "Manage app content and feedback"),
    ("play.manage", "Manage Play Store"),
    ("backups.manage", "Manage backups"),
    ("settings.manage", "Manage settings"),
    ("system.manage", "Manage system actions"),
    ("team.manage", "Invite team and set permissions"),
)


class SetupRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)


class SetupComplete(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    challengeId: str = Field(min_length=36, max_length=36)
    code: str = Field(min_length=6, max_length=6)
    password: str = Field(min_length=12, max_length=72)


class LoginBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=72)


class LoginVerify(BaseModel):
    challengeId: str = Field(min_length=36, max_length=36)
    code: str = Field(min_length=6, max_length=6)


class InviteBody(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    fullName: str = Field(default="", max_length=191)
    permissions: list[str] = Field(min_length=1, max_length=len(_PERMISSIONS))


class InviteAccept(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    challengeId: str = Field(min_length=36, max_length=36)
    code: str = Field(min_length=6, max_length=6)
    password: str = Field(min_length=12, max_length=72)


class PermissionsBody(BaseModel):
    permissions: list[str] = Field(min_length=1, max_length=len(_PERMISSIONS))


@dataclass(frozen=True)
class AdminPrincipal:
    id: str
    email: str
    full_name: str
    permissions: tuple[str, ...]
    is_owner: bool

    def can(self, permission: str) -> bool:
        return self.is_owner or "*" in self.permissions or permission in self.permissions


def _require_db() -> None:
    if not db.enabled():
        raise HTTPException(status_code=503, detail="Admin storage is not configured.")


def _email(value: str) -> str:
    address = value.strip().lower()
    if not _EMAIL.fullmatch(address):
        raise HTTPException(status_code=422, detail="Enter a valid email address.")
    return address


def _sql_now() -> datetime:
    return db._to_naive_utc(db.now_utc())


def _permissions(value: Any, *, is_owner: bool = False) -> tuple[str, ...]:
    if is_owner:
        return ("*",)
    try:
        parsed = json.loads(value or "[]") if isinstance(value, str) else value
    except (TypeError, ValueError):
        parsed = []
    if not isinstance(parsed, list):
        return ()
    return tuple(str(item) for item in parsed if str(item) in {p[0] for p in _PERMISSIONS})


def _public_user(row: dict[str, Any]) -> dict[str, Any]:
    owner = bool(row.get("is_owner"))
    return {
        "id": row["id"],
        "email": row["email"],
        "fullName": row.get("full_name") or "",
        "permissions": list(_permissions(row.get("permissions"), is_owner=owner)),
        "isOwner": owner,
        "isActive": bool(row.get("is_active")),
        "hasPassword": bool(row.get("password_hash")),
        "lastLoginAt": row.get("last_login_at").isoformat() if row.get("last_login_at") else None,
    }


def _challenge_digest(challenge_id: str, email: str, purpose: str, code: str) -> str:
    material = f"{challenge_id}:{email}:{purpose}:{code}".encode()
    return hmac.new(settings.auth_secret.encode(), material, hashlib.sha256).hexdigest()


def _token_digest(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def _issue_challenge(
    *,
    email: str,
    purpose: str,
    admin_id: str | None = None,
    invite_id: str | None = None,
    recipient_name: str = "",
) -> dict[str, Any]:
    now = _sql_now()
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT created_at FROM admin_auth_challenges "
                "WHERE email=%s AND purpose=%s ORDER BY created_at DESC LIMIT 1",
                (email, purpose),
            )
            previous = cur.fetchone()
            if previous:
                created = previous["created_at"]
                if created.tzinfo is None:
                    created = created.replace(tzinfo=timezone.utc)
                retry = int(
                    (created + timedelta(seconds=settings.otp_resend_seconds) - datetime.now(timezone.utc)).total_seconds()
                )
                if retry > 0:
                    raise HTTPException(
                        status_code=429,
                        detail=f"Wait {retry} seconds before requesting another code.",
                    )

    challenge_id = str(uuid.uuid4())
    code = f"{secrets.randbelow(1_000_000):06d}"
    expires = now + timedelta(seconds=settings.otp_ttl_seconds)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "DELETE FROM admin_auth_challenges WHERE email=%s AND purpose=%s",
                (email, purpose),
            )
            cur.execute(
                "INSERT INTO admin_auth_challenges "
                "(id, admin_id, invite_id, email, purpose, code_hash, attempts, created_at, expires_at) "
                "VALUES (%s, %s, %s, %s, %s, %s, 0, %s, %s)",
                (
                    challenge_id,
                    admin_id,
                    invite_id,
                    email,
                    purpose,
                    _challenge_digest(challenge_id, email, purpose, code),
                    now,
                    expires,
                ),
            )

    channel = email_sender.send_otp_code(
        email=email,
        code=code,
        ttl_seconds=settings.otp_ttl_seconds,
        purpose=purpose,
        recipient_name=recipient_name,
        allow_console_fallback=settings.environment.lower() != "production",
        action_url=(
            f"{settings.admin_panel_url.rstrip('/')}/accept-invite"
            f"?challenge={challenge_id}"
            if purpose == "admin_invite"
            else ""
        ),
    )
    if channel == "unavailable":
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM admin_auth_challenges WHERE id=%s", (challenge_id,))
        raise HTTPException(
            status_code=503,
            detail="Verification email could not be delivered. Check the backend SMTP settings.",
        )
    response: dict[str, Any] = {
        "challengeId": challenge_id,
        "expiresInSeconds": settings.otp_ttl_seconds,
        "delivery": channel,
    }
    if channel == "console" and settings.environment.lower() != "production":
        response["devCode"] = code
    return response


def _consume_challenge(
    challenge_id: str, code: str, *, purpose: str, email: str | None = None
) -> dict[str, Any]:
    _require_db()
    failure = ""
    result: dict[str, Any] | None = None
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM admin_auth_challenges WHERE id=%s FOR UPDATE",
                (challenge_id,),
            )
            challenge = cur.fetchone()
            if challenge is None or challenge["purpose"] != purpose:
                failure = "Request a new verification code."
            elif email is not None and challenge["email"] != email:
                failure = "That code is not valid for this email."
            else:
                expiry = challenge["expires_at"]
                if expiry.tzinfo is None:
                    expiry = expiry.replace(tzinfo=timezone.utc)
                if datetime.now(timezone.utc) >= expiry:
                    cur.execute("DELETE FROM admin_auth_challenges WHERE id=%s", (challenge_id,))
                    failure = "That code expired. Request a new one."
                else:
                    expected = _challenge_digest(
                        challenge_id, challenge["email"], purpose, code
                    )
                    if not hmac.compare_digest(challenge["code_hash"], expected):
                        attempts = int(challenge["attempts"]) + 1
                        if attempts >= settings.otp_max_attempts:
                            cur.execute("DELETE FROM admin_auth_challenges WHERE id=%s", (challenge_id,))
                            failure = "Too many attempts. Request a new code."
                        else:
                            cur.execute(
                                "UPDATE admin_auth_challenges SET attempts=%s WHERE id=%s",
                                (attempts, challenge_id),
                            )
                            failure = "That code is not correct."
                    else:
                        cur.execute("DELETE FROM admin_auth_challenges WHERE id=%s", (challenge_id,))
                        result = challenge
    if failure:
        raise HTTPException(status_code=400, detail=failure)
    if result is None:
        raise HTTPException(status_code=400, detail="Request a new verification code.")
    return result


def _session_principal(authorization: str | None) -> tuple[str, AdminPrincipal]:
    _require_db()
    token = ""
    if authorization:
        parts = authorization.split()
        if len(parts) == 2 and parts[0].lower() == "bearer":
            token = parts[1]
    if not token:
        raise HTTPException(status_code=401, detail="Sign in to use the control panel.")

    token_hash = _token_digest(token)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT u.id, u.email, u.full_name, u.permissions, u.is_owner, u.is_active, "
                "s.expires_at FROM admin_sessions s JOIN admin_users u ON u.id=s.admin_id "
                "WHERE s.token_hash=%s LIMIT 1",
                (token_hash,),
            )
            row = cur.fetchone()
            if row is None or not row.get("is_active"):
                raise HTTPException(status_code=401, detail="Your session expired. Sign in again.")
            expiry = row["expires_at"]
            if expiry.tzinfo is None:
                expiry = expiry.replace(tzinfo=timezone.utc)
            if datetime.now(timezone.utc) >= expiry:
                cur.execute("DELETE FROM admin_sessions WHERE token_hash=%s", (token_hash,))
                raise HTTPException(status_code=401, detail="Your session expired. Sign in again.")
            cur.execute(
                "UPDATE admin_sessions SET last_used_at=%s WHERE token_hash=%s",
                (_sql_now(), token_hash),
            )

    principal = AdminPrincipal(
        id=row["id"],
        email=row["email"],
        full_name=row.get("full_name") or "",
        permissions=_permissions(row.get("permissions"), is_owner=bool(row.get("is_owner"))),
        is_owner=bool(row.get("is_owner")),
    )
    return token_hash, principal


def require_admin(authorization: str | None = Header(default=None)) -> AdminPrincipal:
    return _session_principal(authorization)[1]


def _require_permission(actor: AdminPrincipal, permission: str) -> None:
    if not actor.can(permission):
        raise HTTPException(status_code=403, detail="You do not have permission to do that.")


def ensure_bootstrap_owner() -> None:
    """Create the configured owner row without assigning a password."""
    email = _email(settings.admin_owner_email)
    now = _sql_now()
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT id, email FROM admin_users WHERE is_owner=1 LIMIT 1 FOR UPDATE")
            owner = cur.fetchone()
            if owner:
                if owner["email"].lower() != email:
                    raise RuntimeError(
                        "ADMIN_OWNER_EMAIL does not match the existing MySQL owner account. "
                        "Change it only through the Admin team-account recovery procedure."
                    )
                return
            cur.execute("SELECT id FROM admin_users WHERE email=%s LIMIT 1 FOR UPDATE", (email,))
            existing = cur.fetchone()
            if existing:
                cur.execute(
                    "UPDATE admin_users SET is_owner=1, permissions=%s WHERE id=%s",
                    (json.dumps(["*"]), existing["id"]),
                )
                return
            cur.execute(
                "INSERT INTO admin_users "
                "(id, email, full_name, password_hash, password_salt, permissions, "
                "is_owner, is_active, created_at, updated_at) "
                "VALUES (%s, %s, %s, NULL, NULL, %s, 1, 1, %s, %s)",
                (
                    str(uuid.uuid4()),
                    email,
                    "Kontaa owner",
                    json.dumps(["*"]),
                    now,
                    now,
                ),
            )
    log.info("Bootstrapped the Admin owner account for %s without a password", email)


@router.post("/api/v1/admin/auth/setup/request")
def request_owner_setup(body: SetupRequest) -> dict[str, Any]:
    _require_db()
    address = _email(body.email)
    if address != settings.admin_owner_email.strip().lower():
        return {"sent": True, "message": "If setup is available, a code has been emailed."}
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, password_hash, is_active FROM admin_users WHERE email=%s AND is_owner=1 LIMIT 1",
                (address,),
            )
            owner = cur.fetchone()
    if owner is None or not owner["is_active"] or owner.get("password_hash"):
        return {"sent": True, "message": "If setup is available, a code has been emailed."}
    result = _issue_challenge(email=address, purpose="admin_setup", admin_id=owner["id"])
    return {"sent": True, **result}


@router.post("/api/v1/admin/auth/setup/complete")
def complete_owner_setup(body: SetupComplete) -> dict[str, bool]:
    _require_db()
    address = _email(body.email)
    challenge = _consume_challenge(
        body.challengeId, body.code, purpose="admin_setup", email=address
    )
    password_hash, salt = passwords.hash_password(body.password)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE admin_users SET password_hash=%s, password_salt=%s, updated_at=%s "
                "WHERE id=%s AND is_owner=1 AND password_hash IS NULL",
                (password_hash, salt, _sql_now(), challenge["admin_id"]),
            )
            if cur.rowcount != 1:
                raise HTTPException(status_code=409, detail="Owner password setup is no longer available.")
    return {"ok": True}


def _login_status(email: str, client_key: str) -> None:
    now = _sql_now()
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT failures, window_start, locked_until FROM admin_login_limits "
                "WHERE email=%s AND client_key=%s LIMIT 1",
                (email, client_key),
            )
            state = cur.fetchone()
    if not state or not state.get("locked_until"):
        return
    locked = state["locked_until"]
    if locked.tzinfo is None:
        locked = locked.replace(tzinfo=timezone.utc)
    now_aware = now.replace(tzinfo=timezone.utc)
    if now_aware < locked:
        retry = max(1, int((locked - now_aware).total_seconds()))
        raise HTTPException(
            status_code=429,
            detail=f"Too many sign-in attempts. Try again in {retry} seconds.",
        )


def _record_login_failure(email: str, client_key: str, *, success: bool) -> None:
    now = _sql_now()
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT failures, window_start FROM admin_login_limits "
                "WHERE email=%s AND client_key=%s FOR UPDATE",
                (email, client_key),
            )
            state = cur.fetchone()
            if success:
                cur.execute(
                    "DELETE FROM admin_login_limits WHERE email=%s AND client_key=%s",
                    (email, client_key),
                )
                return
            failures = int(state["failures"]) + 1 if state else 1
            window_start = state["window_start"] if state else now
            if state:
                started = window_start
                if started.tzinfo is None:
                    started = started.replace(tzinfo=timezone.utc)
                if datetime.now(timezone.utc) - started >= timedelta(minutes=15):
                    failures = 1
                    window_start = now
            locked_until = now + timedelta(minutes=15) if failures >= 5 else None
            cur.execute(
                "INSERT INTO admin_login_limits (email, client_key, failures, window_start, locked_until) "
                "VALUES (%s, %s, %s, %s, %s) ON DUPLICATE KEY UPDATE "
                "failures=VALUES(failures), window_start=VALUES(window_start), "
                "locked_until=VALUES(locked_until)",
                (email, client_key, failures, window_start, locked_until),
            )


@router.post("/api/v1/admin/auth/login")
def login(body: LoginBody, request: Request) -> dict[str, Any]:
    _require_db()
    address = _email(body.email)
    client = request.client.host if request.client else "unknown"
    client_key = hashlib.sha256(client.encode()).hexdigest()
    _login_status(address, client_key)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, email, full_name, password_hash, password_salt, is_active "
                "FROM admin_users WHERE email=%s LIMIT 1",
                (address,),
            )
            user = cur.fetchone()
    if (
        user is None
        or not user.get("is_active")
        or not passwords.verify_password(
            body.password, user.get("password_hash"), user.get("password_salt")
        )
    ):
        _record_login_failure(address, client_key, success=False)
        raise HTTPException(status_code=401, detail="Email or password was not accepted.")
    _record_login_failure(address, client_key, success=True)
    challenge = _issue_challenge(
        email=address,
        purpose="admin_login",
        admin_id=user["id"],
        recipient_name=user.get("full_name") or "",
    )
    return {
        "requiresSecondFactor": True,
        "email": address,
        **challenge,
    }


@router.post("/api/v1/admin/auth/login/verify")
def verify_login(body: LoginVerify) -> dict[str, Any]:
    challenge = _consume_challenge(body.challengeId, body.code, purpose="admin_login")
    now = _sql_now()
    token = secrets.token_urlsafe(48)
    token_hash = _token_digest(token)
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM admin_users WHERE id=%s AND is_active=1 LIMIT 1",
                (challenge["admin_id"],),
            )
            user = cur.fetchone()
            if user is None:
                raise HTTPException(status_code=401, detail="This Admin account is inactive.")
            cur.execute(
                "INSERT INTO admin_sessions (token_hash, admin_id, created_at, expires_at, last_used_at) "
                "VALUES (%s, %s, %s, %s, %s)",
                (token_hash, user["id"], now, now + SESSION_TTL, now),
            )
            cur.execute(
                "UPDATE admin_users SET last_login_at=%s WHERE id=%s",
                (now, user["id"]),
            )
    return {
        "token": token,
        "expiresInSeconds": int(SESSION_TTL.total_seconds()),
        "account": _public_user(user),
    }


@router.get("/api/v1/admin/auth/me")
def me(actor: AdminPrincipal = Depends(require_admin)) -> dict[str, Any]:
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM admin_users WHERE id=%s LIMIT 1", (actor.id,))
            row = cur.fetchone()
    if row is None:
        raise HTTPException(status_code=401, detail="This Admin account is unavailable.")
    return {"account": _public_user(row)}


@router.get("/api/v1/admin/overview")
def overview(actor: AdminPrincipal = Depends(require_admin)) -> dict[str, Any]:
    _require_permission(actor, "overview.view")
    counts: dict[str, int] = {}
    with db.connection() as conn:
        with conn.cursor() as cur:
            for name, table, condition in (
                ("schools", "schools", ""),
                ("schoolUsers", "users", " WHERE is_active=1"),
                ("syncedRecords", "sync_records", ""),
                ("adminUsers", "admin_users", " WHERE is_active=1"),
                ("activeLicences", "licences", " WHERE status='active'"),
            ):
                cur.execute(f"SELECT COUNT(*) AS n FROM `{table}`{condition}")
                counts[name] = int((cur.fetchone() or {}).get("n") or 0)
            cur.execute(
                "SELECT action, target, detail, created_at FROM admin_audit_events "
                "ORDER BY id DESC LIMIT 8"
            )
            events = list(cur.fetchall())
    return {
        "counts": counts,
        "recentActivity": [
            {
                "action": row["action"],
                "target": row.get("target") or "",
                "detail": row.get("detail") or "",
                "at": row["created_at"].isoformat(),
            }
            for row in events
        ],
    }


@router.post("/api/v1/admin/auth/logout")
def logout(authorization: str | None = Header(default=None)) -> dict[str, bool]:
    if authorization:
        parts = authorization.split()
        if len(parts) == 2 and parts[0].lower() == "bearer":
            token_hash = _token_digest(parts[1])
            with db.connection() as conn:
                with conn.cursor() as cur:
                    cur.execute("DELETE FROM admin_sessions WHERE token_hash=%s", (token_hash,))
    return {"signedOut": True}


@router.get("/api/v1/admin/team")
def list_team(actor: AdminPrincipal = Depends(require_admin)) -> dict[str, Any]:
    _require_permission(actor, "team.manage")
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM admin_users ORDER BY is_owner DESC, email"
            )
            users = list(cur.fetchall())
            cur.execute(
                "SELECT i.id, i.email, i.full_name, i.permissions, i.created_at, i.expires_at, "
                "u.email AS invited_by FROM admin_invites i "
                "LEFT JOIN admin_users u ON u.id=i.invited_by "
                "WHERE i.accepted_at IS NULL AND i.expires_at>%s ORDER BY i.created_at DESC",
                (_sql_now(),),
            )
            invites = list(cur.fetchall())
    return {
        "users": [_public_user(row) for row in users],
        "invites": [
            {
                "id": row["id"],
                "email": row["email"],
                "fullName": row.get("full_name") or "",
                "permissions": list(_permissions(row.get("permissions"))),
                "invitedBy": row.get("invited_by") or "",
                "createdAt": row["created_at"].isoformat(),
                "expiresAt": row["expires_at"].isoformat(),
            }
            for row in invites
        ],
        "permissionCatalog": [
            {"id": key, "label": label} for key, label in _PERMISSIONS
        ],
    }


@router.post("/api/v1/admin/team/invites")
def create_invite(
    body: InviteBody, actor: AdminPrincipal = Depends(require_admin)
) -> dict[str, Any]:
    _require_permission(actor, "team.manage")
    address = _email(body.email)
    selected = list(dict.fromkeys(body.permissions))
    allowed = {key for key, _ in _PERMISSIONS}
    if not selected or any(permission not in allowed for permission in selected):
        raise HTTPException(status_code=422, detail="Choose valid Admin permissions.")
    if not actor.is_owner and not set(selected).issubset(actor.permissions):
        raise HTTPException(
            status_code=403,
            detail="You cannot grant permissions you do not have.",
        )
    invite_id = str(uuid.uuid4())
    now = _sql_now()
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id FROM admin_users WHERE email=%s LIMIT 1",
                (address,),
            )
            if cur.fetchone():
                raise HTTPException(status_code=409, detail="That email already has an Admin account.")
            cur.execute(
                "SELECT id FROM admin_invites WHERE email=%s AND accepted_at IS NULL AND expires_at>%s LIMIT 1",
                (address, now),
            )
            if cur.fetchone():
                raise HTTPException(status_code=409, detail="An invitation is already pending for that email.")
            cur.execute(
                "INSERT INTO admin_invites "
                "(id, email, full_name, permissions, invited_by, created_at, expires_at, accepted_at) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s, NULL)",
                (
                    invite_id,
                    address,
                    body.fullName.strip(),
                    json.dumps(selected),
                    actor.id,
                    now,
                    now + INVITE_TTL,
                ),
            )
    try:
        challenge = _issue_challenge(
            email=address,
            purpose="admin_invite",
            invite_id=invite_id,
            recipient_name=body.fullName.strip(),
        )
    except Exception:
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM admin_invites WHERE id=%s", (invite_id,))
        raise
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO admin_audit_events (actor_id, action, target, detail, created_at) "
                "VALUES (%s, 'invite', %s, %s, %s)",
                (actor.id, address, ",".join(selected)[:512], now),
            )
    accept_url = (
        f"{settings.admin_panel_url.rstrip('/')}/accept-invite"
        f"?challenge={challenge['challengeId']}"
    )
    return {"inviteId": invite_id, "acceptUrl": accept_url, **challenge}


@router.post("/api/v1/admin/team/invites/accept")
def accept_invite(body: InviteAccept) -> dict[str, bool]:
    _require_db()
    address = _email(body.email)
    challenge = _consume_challenge(
        body.challengeId, body.code, purpose="admin_invite", email=address
    )
    password_hash, salt = passwords.hash_password(body.password)
    invite_id = challenge.get("invite_id")
    now = _sql_now()
    with db.transaction() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM admin_invites WHERE id=%s AND email=%s "
                "AND accepted_at IS NULL AND expires_at>%s FOR UPDATE",
                (invite_id, address, now),
            )
            invite = cur.fetchone()
            if invite is None:
                raise HTTPException(status_code=400, detail="That invitation expired or was already used.")
            cur.execute(
                "INSERT INTO admin_users "
                "(id, email, full_name, password_hash, password_salt, permissions, "
                "is_owner, is_active, created_at, updated_at) "
                "VALUES (%s, %s, %s, %s, %s, %s, 0, 1, %s, %s)",
                (
                    str(uuid.uuid4()),
                    address,
                    invite.get("full_name") or "",
                    password_hash,
                    salt,
                    invite["permissions"],
                    now,
                    now,
                ),
            )
            cur.execute(
                "UPDATE admin_invites SET accepted_at=%s WHERE id=%s",
                (now, invite_id),
            )
            cur.execute(
                "INSERT INTO admin_audit_events (actor_id, action, target, detail, created_at) "
                "VALUES (%s, 'invite.accept', %s, '', %s)",
                (invite["invited_by"], address, now),
            )
    return {"ok": True}


@router.delete("/api/v1/admin/team/invites/{invite_id}")
def revoke_invite(
    invite_id: str, actor: AdminPrincipal = Depends(require_admin)
) -> dict[str, bool]:
    _require_permission(actor, "team.manage")
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "DELETE FROM admin_invites WHERE id=%s AND accepted_at IS NULL",
                (invite_id,),
            )
            if cur.rowcount != 1:
                raise HTTPException(status_code=404, detail="That pending invitation was not found.")
            cur.execute(
                "DELETE FROM admin_auth_challenges WHERE invite_id=%s",
                (invite_id,),
            )
            cur.execute(
                "INSERT INTO admin_audit_events (actor_id, action, target, detail, created_at) "
                "VALUES (%s, 'invite.revoke', %s, '', %s)",
                (actor.id, invite_id, _sql_now()),
            )
    return {"ok": True}


@router.put("/api/v1/admin/team/users/{admin_id}/permissions")
def update_permissions(
    admin_id: str,
    body: PermissionsBody,
    actor: AdminPrincipal = Depends(require_admin),
) -> dict[str, Any]:
    _require_permission(actor, "team.manage")
    selected = list(dict.fromkeys(body.permissions))
    allowed = {key for key, _ in _PERMISSIONS}
    if not selected or any(permission not in allowed for permission in selected):
        raise HTTPException(status_code=422, detail="Choose valid Admin permissions.")
    if not actor.is_owner and not set(selected).issubset(actor.permissions):
        raise HTTPException(status_code=403, detail="You cannot grant permissions you do not have.")
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM admin_users WHERE id=%s LIMIT 1", (admin_id,))
            target = cur.fetchone()
            if target is None:
                raise HTTPException(status_code=404, detail="That Admin account was not found.")
            if target.get("is_owner"):
                raise HTTPException(status_code=403, detail="The owner permissions cannot be changed here.")
            cur.execute(
                "UPDATE admin_users SET permissions=%s, updated_at=%s WHERE id=%s",
                (json.dumps(selected), _sql_now(), admin_id),
            )
            cur.execute(
                "INSERT INTO admin_audit_events (actor_id, action, target, detail, created_at) "
                "VALUES (%s, 'permissions.update', %s, %s, %s)",
                (actor.id, target["email"], ",".join(selected)[:512], _sql_now()),
            )
    target["permissions"] = json.dumps(selected)
    return {"user": _public_user(target)}


@router.post("/api/v1/admin/team/users/{admin_id}/deactivate")
def deactivate_admin(
    admin_id: str, actor: AdminPrincipal = Depends(require_admin)
) -> dict[str, bool]:
    _require_permission(actor, "team.manage")
    if admin_id == actor.id:
        raise HTTPException(status_code=409, detail="You cannot deactivate your own account.")
    with db.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT is_owner, email FROM admin_users WHERE id=%s LIMIT 1", (admin_id,))
            target = cur.fetchone()
            if target is None:
                raise HTTPException(status_code=404, detail="That Admin account was not found.")
            if target.get("is_owner"):
                raise HTTPException(status_code=403, detail="The owner account cannot be deactivated here.")
            cur.execute(
                "UPDATE admin_users SET is_active=0, updated_at=%s WHERE id=%s",
                (_sql_now(), admin_id),
            )
            cur.execute("DELETE FROM admin_sessions WHERE admin_id=%s", (admin_id,))
            cur.execute(
                "INSERT INTO admin_audit_events (actor_id, action, target, detail, created_at) "
                "VALUES (%s, 'user.deactivate', %s, '', %s)",
                (actor.id, target["email"], _sql_now()),
            )
    return {"ok": True}
