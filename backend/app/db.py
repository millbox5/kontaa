"""MySQL storage for the school server.

This is the durable home for everything the app syncs. It is deliberately
small and dependency-light: plain pymysql with hand-written SQL, no ORM.

Configuration comes from the environment (see `.env`). The defaults point at a
local MariaDB/MySQL server (`127.0.0.1`, user `root`, password `admin`) so a
fresh checkout works out of the box. Point `MYSQL_*` at the production server
when it is ready — nothing here needs to change.

The database is the single source of truth for synced data. Callers refuse to
serve sync traffic when it is unreachable (the API answers 503) rather than
pretending a write succeeded, so no installation can diverge from the cloud.
"""

from __future__ import annotations

import json
import logging
import zlib
from contextlib import contextmanager
from datetime import datetime, timezone
from typing import Any, Iterator, Sequence

from app.settings import settings

log = logging.getLogger("rssms.db")

try:  # pymysql is in requirements.txt; degrade cleanly if it is missing.
    import pymysql
    from pymysql.cursors import DictCursor

    _HAS_PYMYSQL = True
except Exception:  # pragma: no cover - depends on environment
    pymysql = None  # type: ignore
    DictCursor = None  # type: ignore
    _HAS_PYMYSQL = False


# --------------------------------------------------------------------------- #
# Schema
# --------------------------------------------------------------------------- #

SCHEMA_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS sync_records (
        entity      VARCHAR(64)  NOT NULL,
        record_id   VARCHAR(128) NOT NULL,
        install_id  VARCHAR(64)  NOT NULL,
        operation   VARCHAR(16)  NOT NULL,
        queued_at   DATETIME(6)  NOT NULL,
        remote_id   BIGINT       NULL,
        payload     LONGTEXT     NULL,
        school_code VARCHAR(64)  NULL,
        PRIMARY KEY (entity, record_id),
        KEY idx_sync_pull (queued_at),
        KEY idx_sync_school_pull (school_code, queued_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS schools (
        code       VARCHAR(64)  NOT NULL,
        name       VARCHAR(255) NOT NULL,
        created_at DATETIME(6)  NOT NULL,
        PRIMARY KEY (code)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS users (
        record_id            VARCHAR(64)  NOT NULL,
        install_id           VARCHAR(64)  NOT NULL,
        school_code          VARCHAR(64)  NULL,
        email                VARCHAR(255) NOT NULL,
        username             VARCHAR(255) NOT NULL DEFAULT '',
        full_name            VARCHAR(255) NOT NULL DEFAULT '',
        role                 VARCHAR(64)  NOT NULL DEFAULT '',
        phone                VARCHAR(64)  NOT NULL DEFAULT '',
        department           VARCHAR(128) NOT NULL DEFAULT '',
        is_active            TINYINT(1)   NOT NULL DEFAULT 1,
        must_change_password TINYINT(1)   NOT NULL DEFAULT 0,
        last_login_at        DATETIME(6)  NULL,
        synced_at            DATETIME(6)  NOT NULL,
        PRIMARY KEY (record_id),
        KEY idx_users_email (email),
        KEY idx_users_role (role)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS auth_sessions (
        token        VARCHAR(64)  NOT NULL,
        user_id      VARCHAR(64)  NOT NULL,
        school_code  VARCHAR(64)  NULL,
        install_id   VARCHAR(64)  NOT NULL DEFAULT '',
        created_at   DATETIME(6)  NOT NULL,
        expires_at   DATETIME(6)  NOT NULL,
        last_used_at DATETIME(6)  NULL,
        PRIMARY KEY (token),
        KEY idx_auth_sessions_user (user_id),
        KEY idx_auth_sessions_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_users (
        id            CHAR(36)     NOT NULL,
        email         VARCHAR(254) NOT NULL,
        full_name     VARCHAR(191) NOT NULL DEFAULT '',
        password_hash VARCHAR(128) NULL,
        password_salt VARCHAR(64)  NULL,
        permissions   LONGTEXT     NOT NULL,
        is_owner      TINYINT(1)   NOT NULL DEFAULT 0,
        is_active     TINYINT(1)   NOT NULL DEFAULT 1,
        created_at    DATETIME(6)  NOT NULL,
        updated_at    DATETIME(6)  NOT NULL,
        last_login_at DATETIME(6)  NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_admin_users_email (email),
        KEY idx_admin_users_active (is_active)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_auth_challenges (
        id          CHAR(36)     NOT NULL,
        admin_id    CHAR(36)     NULL,
        invite_id   CHAR(36)     NULL,
        email       VARCHAR(254) NOT NULL,
        purpose     VARCHAR(24)  NOT NULL,
        code_hash   CHAR(64)     NOT NULL,
        attempts    TINYINT      NOT NULL DEFAULT 0,
        created_at  DATETIME(6)  NOT NULL,
        expires_at  DATETIME(6)  NOT NULL,
        PRIMARY KEY (id),
        KEY idx_admin_challenges_email (email, purpose, created_at),
        KEY idx_admin_challenges_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_sessions (
        token_hash   CHAR(64)     NOT NULL,
        admin_id     CHAR(36)     NOT NULL,
        created_at   DATETIME(6)  NOT NULL,
        expires_at   DATETIME(6)  NOT NULL,
        last_used_at DATETIME(6)  NULL,
        PRIMARY KEY (token_hash),
        KEY idx_admin_sessions_user (admin_id),
        KEY idx_admin_sessions_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_login_limits (
        email        VARCHAR(254) NOT NULL,
        client_key   CHAR(64)     NOT NULL,
        failures     SMALLINT     NOT NULL DEFAULT 0,
        window_start DATETIME(6)  NOT NULL,
        locked_until DATETIME(6)  NULL,
        PRIMARY KEY (email, client_key),
        KEY idx_admin_login_lock (locked_until)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_invites (
        id          CHAR(36)     NOT NULL,
        email       VARCHAR(254) NOT NULL,
        full_name   VARCHAR(191) NOT NULL DEFAULT '',
        permissions LONGTEXT     NOT NULL,
        invited_by  CHAR(36)     NOT NULL,
        created_at  DATETIME(6)  NOT NULL,
        expires_at  DATETIME(6)  NOT NULL,
        accepted_at DATETIME(6)  NULL,
        PRIMARY KEY (id),
        KEY idx_admin_invites_email (email),
        KEY idx_admin_invites_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS admin_audit_events (
        id         BIGINT       NOT NULL AUTO_INCREMENT,
        actor_id   CHAR(36)     NULL,
        action     VARCHAR(48)  NOT NULL,
        target     VARCHAR(254) NOT NULL DEFAULT '',
        detail     VARCHAR(512) NOT NULL DEFAULT '',
        created_at DATETIME(6)  NOT NULL,
        PRIMARY KEY (id),
        KEY idx_admin_audit_created (created_at),
        KEY idx_admin_audit_actor (actor_id, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licences (
        licence_id      VARCHAR(64)  NOT NULL,
        school_code     VARCHAR(64)  NOT NULL,
        school_name     VARCHAR(255) NOT NULL,
        plan            VARCHAR(32)  NOT NULL,
        seats           INT          NOT NULL,
        issued_at       DATETIME(6)  NOT NULL,
        expires_at      DATETIME(6)  NOT NULL,
        machine_id      VARCHAR(128) NULL,
        issued_to       VARCHAR(255) NULL,
        notes           TEXT         NULL,
        `key`           LONGTEXT     NULL,
        status          VARCHAR(32)  NOT NULL DEFAULT 'active',
        created_at      DATETIME(6)  NOT NULL,
        revoked_at      DATETIME(6)  NULL,
        revoked_reason  VARCHAR(255) NULL,
        bound_install_id VARCHAR(128) NULL,
        bound_machine_id VARCHAR(128) NULL,
        PRIMARY KEY (licence_id),
        KEY idx_schools_licence (school_code)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_codes (
        id                  CHAR(36)     NOT NULL,
        licence_id          VARCHAR(64)  NOT NULL,
        code_hash           CHAR(64)     NOT NULL,
        seat_no             INT          NOT NULL,
        status              VARCHAR(16)  NOT NULL DEFAULT 'active',
        device_id           CHAR(36)     NULL,
        device_fingerprint  VARCHAR(128) NULL,
        device_name         VARCHAR(191) NULL,
        created_at          DATETIME(6)  NOT NULL,
        activated_at        DATETIME(6)  NULL,
        last_seen_at        DATETIME(6)  NULL,
        revoked_at          DATETIME(6)  NULL,
        replaces            CHAR(36)     NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_licence_code_hash (code_hash),
        KEY idx_licence_codes_licence (licence_id, status)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_devices (
        id                  CHAR(36)     NOT NULL,
        licence_id          VARCHAR(64)  NOT NULL,
        seat_id             CHAR(36)     NULL,
        device_fingerprint  VARCHAR(128) NOT NULL,
        machine_id          VARCHAR(128) NOT NULL DEFAULT '',
        device_name         VARCHAR(191) NOT NULL DEFAULT '',
        install_id          VARCHAR(64)  NOT NULL DEFAULT '',
        app_version         VARCHAR(64)  NOT NULL DEFAULT '',
        status              VARCHAR(24)  NOT NULL DEFAULT 'active',
        pending_fingerprint VARCHAR(128) NULL,
        activated_at        DATETIME(6)  NOT NULL,
        last_seen_at        DATETIME(6)  NOT NULL,
        revoked_at          DATETIME(6)  NULL,
        revoked_reason      VARCHAR(255) NULL,
        kind                VARCHAR(16)  NOT NULL DEFAULT 'computer',
        paired_by           CHAR(36)     NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_licence_device (licence_id, device_fingerprint),
        KEY idx_licence_devices_status (licence_id, status)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_pairings (
        id                CHAR(36)     NOT NULL,
        licence_id        VARCHAR(64)  NOT NULL,
        device_id         CHAR(36)     NOT NULL,
        token_hash        CHAR(64)     NOT NULL,
        created_at        DATETIME(6)  NOT NULL,
        expires_at        DATETIME(6)  NOT NULL,
        used_at           DATETIME(6)  NULL,
        used_by_device_id CHAR(36)     NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_licence_pairing_token (token_hash),
        KEY idx_licence_pairings_licence (licence_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_sessions (
        id           CHAR(36)     NOT NULL,
        licence_id   VARCHAR(64)  NOT NULL,
        device_id    CHAR(36)     NOT NULL,
        refresh_hash CHAR(64)     NOT NULL,
        status       VARCHAR(16)  NOT NULL DEFAULT 'active',
        created_at   DATETIME(6)  NOT NULL,
        expires_at   DATETIME(6)  NOT NULL,
        last_used_at DATETIME(6)  NULL,
        revoked_at   DATETIME(6)  NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_licence_refresh (refresh_hash),
        KEY idx_licence_sessions_device (device_id, status)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_events (
        id         BIGINT       NOT NULL AUTO_INCREMENT,
        event      VARCHAR(48)  NOT NULL,
        licence_id VARCHAR(64)  NULL,
        device_id  CHAR(36)     NULL,
        actor      VARCHAR(191) NOT NULL DEFAULT 'system',
        ip         VARCHAR(64)  NOT NULL DEFAULT '',
        detail     VARCHAR(512) NOT NULL DEFAULT '',
        created_at DATETIME(6)  NOT NULL,
        PRIMARY KEY (id),
        KEY idx_licence_events_licence (licence_id, created_at),
        KEY idx_licence_events_event (event, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS support_issues (
        id           BIGINT       NOT NULL AUTO_INCREMENT,
        issue_key    CHAR(64)     NOT NULL,
        reason       VARCHAR(32)  NOT NULL,
        school_id    VARCHAR(64)  NOT NULL DEFAULT '',
        school_code  VARCHAR(64)  NOT NULL DEFAULT '',
        user_id      VARCHAR(64)  NOT NULL DEFAULT '',
        install_id   VARCHAR(64)  NOT NULL DEFAULT '',
        machine_id   VARCHAR(128) NOT NULL DEFAULT '',
        device_label VARCHAR(191) NOT NULL DEFAULT '',
        app_version  VARCHAR(48)  NOT NULL DEFAULT '',
        kind         VARCHAR(16)  NOT NULL DEFAULT 'computer',
        plan         VARCHAR(64)  NOT NULL DEFAULT '',
        seats        INT          NOT NULL DEFAULT 0,
        seats_used   INT          NOT NULL DEFAULT 0,
        message      VARCHAR(512) NOT NULL DEFAULT '',
        ip           VARCHAR(64)  NOT NULL DEFAULT '',
        status       VARCHAR(16)  NOT NULL DEFAULT 'open',
        occurrences  INT          NOT NULL DEFAULT 1,
        first_seen   DATETIME(6)  NOT NULL,
        last_seen    DATETIME(6)  NOT NULL,
        resolved_at  DATETIME(6)  NULL,
        resolved_by  VARCHAR(191) NOT NULL DEFAULT '',
        resolution   VARCHAR(255) NOT NULL DEFAULT '',
        PRIMARY KEY (id),
        UNIQUE KEY uq_support_issue_key (issue_key),
        KEY idx_support_issues_status (status, last_seen),
        KEY idx_support_issues_school (school_code, status),
        KEY idx_support_issues_install (install_id, status)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS licence_token_jti (
        jti        VARCHAR(64)  NOT NULL,
        licence_id VARCHAR(64)  NOT NULL,
        device_id  CHAR(36)     NULL,
        issued_at  DATETIME(6)  NOT NULL,
        expires_at DATETIME(6)  NOT NULL,
        used_at    DATETIME(6)  NULL,
        PRIMARY KEY (jti),
        KEY idx_licence_jti_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS coupons (
        id            CHAR(36)     NOT NULL,
        code          VARCHAR(64)  NOT NULL,
        percent_off   DECIMAL(5,2) NOT NULL,
        max_uses      INT          NULL,
        used_count    INT          NOT NULL DEFAULT 0,
        valid_from    DATETIME(6)  NULL,
        valid_until   DATETIME(6)  NULL,
        active        TINYINT(1)   NOT NULL DEFAULT 1,
        notes         VARCHAR(255) NOT NULL DEFAULT '',
        created_by    VARCHAR(191) NOT NULL DEFAULT 'admin',
        created_at    DATETIME(6)  NOT NULL,
        updated_at    DATETIME(6)  NOT NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_coupons_code (code)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS plans (
        code                VARCHAR(32)  NOT NULL,
        name                VARCHAR(96)  NOT NULL,
        tier                VARCHAR(16)  NOT NULL DEFAULT 'standard',
        monthly_price       INT          NOT NULL,
        seats               INT          NOT NULL DEFAULT 1,
        max_months          INT          NOT NULL DEFAULT 12,
        description         VARCHAR(255) NOT NULL DEFAULT '',
        active              TINYINT(1)   NOT NULL DEFAULT 1,
        is_default          TINYINT(1)   NOT NULL DEFAULT 0,
        sort_order          INT          NOT NULL DEFAULT 0,
        created_at          DATETIME(6)  NOT NULL,
        updated_at          DATETIME(6)  NOT NULL,
        PRIMARY KEY (code)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS payments (
        id                  CHAR(36)     NOT NULL,
        request_txn_id      VARCHAR(40)  NOT NULL,
        callback_hash       CHAR(64)     NOT NULL,
        poll_hash           CHAR(64)     NOT NULL,
        kind                VARCHAR(16)  NOT NULL DEFAULT 'new',
        status              VARCHAR(16)  NOT NULL DEFAULT 'pending',
        school_code         VARCHAR(64)  NOT NULL,
        school_name         VARCHAR(255) NOT NULL,
        phone               VARCHAR(20)  NOT NULL,
        contact_email       VARCHAR(255) NOT NULL DEFAULT '',
        had_session         TINYINT(1)   NULL,
        months              INT          NOT NULL,
        unit_price          INT          NOT NULL,
        subtotal            INT          NOT NULL,
        coupon_id           CHAR(36)     NULL,
        coupon_code         VARCHAR(64)  NULL,
        discount_percent    DECIMAL(5,2) NOT NULL DEFAULT 0,
        discount            INT          NOT NULL DEFAULT 0,
        amount              INT          NOT NULL,
        currency            VARCHAR(8)   NOT NULL DEFAULT 'RWF',
        licence_id          VARCHAR(64)  NULL,
        install_id          VARCHAR(64)  NOT NULL DEFAULT '',
        device_fingerprint  VARCHAR(128) NOT NULL DEFAULT '',
        machine_id          VARCHAR(128) NOT NULL DEFAULT '',
        device_name         VARCHAR(191) NOT NULL DEFAULT '',
        app_version         VARCHAR(64)  NOT NULL DEFAULT '',
        provider_txn_id     VARCHAR(64)  NULL,
        provider_ref        VARCHAR(64)  NULL,
        provider_code       VARCHAR(16)  NULL,
        provider_message    VARCHAR(255) NULL,
        activation_code     VARCHAR(16)  NULL,
        created_at          DATETIME(6)  NOT NULL,
        updated_at          DATETIME(6)  NOT NULL,
        paid_at             DATETIME(6)  NULL,
        fulfilled_at        DATETIME(6)  NULL,
        claimed_at          DATETIME(6)  NULL,
        PRIMARY KEY (id),
        UNIQUE KEY uq_payments_request (request_txn_id),
        KEY idx_payments_school (school_code, created_at),
        KEY idx_payments_status (status, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS app_settings (
        name        VARCHAR(191) NOT NULL,
        value       TEXT         NULL,
        updated_at  DATETIME(6)  NOT NULL,
        PRIMARY KEY (name)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE OR REPLACE VIEW activations AS
    SELECT l.licence_id,
           l.school_code,
           l.school_name,
           l.plan,
           l.seats,
           l.bound_install_id AS install_id,
           l.bound_machine_id AS machine_id,
           l.issued_at,
           l.expires_at,
           l.status
    FROM licences l
    WHERE l.bound_install_id IS NOT NULL
    """,
)


# --------------------------------------------------------------------------- #
# Connection handling
# --------------------------------------------------------------------------- #


def enabled() -> bool:
    """Whether a MySQL server has been configured at all."""
    return _HAS_PYMYSQL and bool(settings.mysql_host and settings.mysql_user)


@contextmanager
def connection(*, with_database: bool = True) -> Iterator[Any]:
    """Yield a fresh connection and close it afterwards.

    A connection per call keeps things thread-safe: FastAPI runs sync handlers
    in a worker thread pool, and a single shared connection would corrupt its
    protocol when two requests interleave.
    """
    if pymysql is None:
        raise RuntimeError("pymysql is not installed")

    conn = pymysql.connect(
        host=settings.mysql_host,
        port=settings.mysql_port,
        user=settings.mysql_user,
        password=settings.mysql_password,
        database=settings.mysql_database if with_database else None,
        charset="utf8mb4",
        cursorclass=DictCursor,
        autocommit=True,
        connect_timeout=5,
    )
    try:
        yield conn
    finally:
        conn.close()


@contextmanager
def transaction() -> Iterator[Any]:
    """A connection whose writes commit together or not at all."""
    if pymysql is None:
        raise RuntimeError("pymysql is not installed")
    conn = pymysql.connect(
        host=settings.mysql_host,
        port=settings.mysql_port,
        user=settings.mysql_user,
        password=settings.mysql_password,
        database=settings.mysql_database,
        charset="utf8mb4",
        cursorclass=DictCursor,
        autocommit=False,
        connect_timeout=5,
    )
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def _migrate_sync_records(conn: Any) -> None:
    """Move an old per-install ``sync_records`` to the shared cloud layout.

    Older databases keyed rows by ``(install_id, entity, record_id)``, which
    kept every installation's data private: another user pulling from the
    cloud could never see it. The shared layout keys rows by
    ``(entity, record_id)`` so one canonical row serves every install, and
    ``install_id`` simply records who last wrote it.

    The migration is idempotent: a table in the new shape is left alone, and
    a backup copy of the old rows is taken before any change.
    """
    with conn.cursor() as cur:
        cur.execute("SHOW KEYS FROM sync_records WHERE Key_name='PRIMARY'")
        pk = [row["Column_name"] for row in sorted(
            cur.fetchall(), key=lambda row: row["Seq_in_index"]
        )]
        if pk == ["entity", "record_id"]:
            pass  # already the shared layout
        elif pk == ["install_id", "entity", "record_id"] or pk == ["entity", "record_id", "install_id"]:
            # Keep the newest row per record before dropping the install scoping.
            cur.execute(
                "CREATE TABLE IF NOT EXISTS sync_records_bak AS "
                "SELECT * FROM sync_records"
            )
            cur.execute(
                "DELETE t FROM sync_records t "
                "JOIN sync_records r "
                "  ON t.entity = r.entity AND t.record_id = r.record_id "
                " AND (r.queued_at > t.queued_at "
                "      OR (r.queued_at = t.queued_at "
                "          AND r.install_id > t.install_id))"
            )
            dropped = cur.rowcount
            cur.execute(
                "ALTER TABLE sync_records DROP PRIMARY KEY, "
                "ADD PRIMARY KEY (entity, record_id)"
            )
            log.info(
                "sync_records migrated to the shared cloud layout "
                "(%s duplicate rows collapsed)",
                dropped,
            )
        else:  # pragma: no cover - unexpected custom schema
            raise RuntimeError(
                f"sync_records has an unexpected primary key: {pk}"
            )

        cur.execute("SHOW KEYS FROM sync_records WHERE Key_name='idx_sync_pull'")
        pull_key = [
            row["Column_name"]
            for row in sorted(
                cur.fetchall(), key=lambda row: row["Seq_in_index"]
            )
        ]
        if pull_key != ["queued_at"]:
            if pull_key:
                cur.execute("ALTER TABLE sync_records DROP KEY idx_sync_pull")
            cur.execute(
                "ALTER TABLE sync_records ADD KEY idx_sync_pull (queued_at)"
            )

        # remote_id must be identical for a record whichever install writes
        # it, so refresh every row with the shared hash.
        cur.execute("SELECT entity, record_id FROM sync_records")
        for row in cur.fetchall():
            cur.execute(
                "UPDATE sync_records SET remote_id=%s "
                "WHERE entity=%s AND record_id=%s",
                (remote_id(row["entity"], row["record_id"]),
                 row["entity"], row["record_id"]),
            )


def _ensure_school_columns(conn: Any) -> None:
    """Add the tenant column used to scope users and roles on pull.

    Existing rows stay NULL: they predate school scoping and must not be
    handed to every installation. A client that sends ``schoolCode`` only
    receives rows explicitly stamped with that code.
    """
    additions = (
        ("sync_records", "school_code", "VARCHAR(64) NULL"),
        ("users", "school_code", "VARCHAR(64) NULL"),
    )
    with conn.cursor() as cur:
        for table, name, definition in additions:
            try:
                cur.execute(
                    f"ALTER TABLE `{table}` ADD COLUMN `{name}` {definition}"
                )
            except Exception as exc:  # duplicate column / permissions
                if "Duplicate column" not in str(exc) and "1060" not in str(exc):
                    raise
        try:
            cur.execute(
                "ALTER TABLE sync_records "
                "ADD KEY idx_sync_school_pull (school_code, queued_at)"
            )
        except Exception as exc:  # duplicate key
            if "Duplicate key name" not in str(exc) and "1061" not in str(exc):
                raise


def _backfill_mirrors(conn: Any) -> None:
    """Fill the readable tables (users, schools) from what already synced.

    Older deployments kept accounts only as JSON payloads inside
    ``sync_records``; this makes the database legible from the first boot
    after the upgrade without waiting for new pushes. Idempotent.
    """
    with conn.cursor() as cur:
        cur.execute(
            "SELECT entity, record_id, install_id, payload FROM sync_records "
            "WHERE entity IN ('users', 'schools') AND payload IS NOT NULL"
        )
        rows = cur.fetchall()
        users = schools = 0
        for row in rows:
            try:
                data = json.loads(row["payload"])
            except (TypeError, ValueError):
                continue
            if not isinstance(data, dict):
                continue
            if row["entity"] == "users":
                record_id = str(data.get("id") or row["record_id"])
                email = str(data.get("email") or "").strip().lower()
                if not record_id or not email:
                    continue
                data.setdefault("id", record_id)
                cur.execute(
                    "INSERT INTO users (record_id, install_id, email, "
                    "username, full_name, role, phone, department, is_active, "
                    "must_change_password, last_login_at, synced_at) "
                    "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) "
                    "ON DUPLICATE KEY UPDATE "
                    "install_id=VALUES(install_id), email=VALUES(email), "
                    "username=VALUES(username), full_name=VALUES(full_name), "
                    "role=VALUES(role), phone=VALUES(phone), "
                    "department=VALUES(department), is_active=VALUES(is_active), "
                    "must_change_password=VALUES(must_change_password), "
                    "last_login_at=VALUES(last_login_at), synced_at=VALUES(synced_at)",
                    (
                        record_id,
                        row["install_id"],
                        email,
                        str(data.get("username") or ""),
                        str(data.get("full_name") or ""),
                        str(data.get("role_id") or data.get("role") or ""),
                        str(data.get("phone") or ""),
                        str(data.get("department") or ""),
                        1 if data.get("is_active", 1) in (1, True, "1") else 0,
                        1 if data.get("must_change_password", 0) in (1, True, "1")
                        else 0,
                        _parse_dt(data.get("last_login_at")),
                        _to_naive_utc(now_utc()),
                    ),
                )
                users += 1
            else:
                code = str(data.get("code") or row["record_id"]).strip()
                name = str(data.get("name") or "").strip()
                if not code:
                    continue
                cur.execute(
                    "REPLACE INTO schools (code, name, created_at) "
                    "VALUES (%s, %s, %s)",
                    (code, name or code, _to_naive_utc(now_utc())),
                )
                schools += 1
        if users or schools:
            log.info(
                "Backfilled readable mirrors: %s users, %s schools", users, schools
            )


def _ensure_auth_columns(conn: Any) -> None:
    """Columns that back username/password sign-in and admin deactivation.

    These live on the readable mirror tables and are *server-authoritative*:
    the sync path (``upsert_user``/``_backfill_mirrors``) never writes them, so
    a password or a deactivation cannot be undone by a client pushing an old
    copy of the account.
    """
    additions = (
        ("users", "password_hash", "VARCHAR(255) NULL"),
        ("users", "password_salt", "VARCHAR(64) NULL"),
        ("users", "deactivated_at", "DATETIME(6) NULL"),
        ("schools", "deactivated_at", "DATETIME(6) NULL"),
    )
    with conn.cursor() as cur:
        for table, name, definition in additions:
            try:
                cur.execute(
                    f"ALTER TABLE `{table}` ADD COLUMN `{name}` {definition}"
                )
            except Exception as exc:  # duplicate column / permissions
                if "Duplicate column" not in str(exc) and "1060" not in str(exc):
                    raise


def _ensure_licence_columns(conn: Any) -> None:
    """Add columns introduced after the first licences table shipped.

    MySQL has no ``ADD COLUMN IF NOT EXISTS`` on older MariaDB releases, so a
    duplicate-column error is the idempotent signal to move on.
    """
    additions = (
        ("features", "LONGTEXT NULL"),
        ("suspended_at", "DATETIME(6) NULL"),
        ("suspended_reason", "VARCHAR(255) NULL"),
        # The price plan a renewal is charged at (plans.code); NULL for
        # licences issued by hand before plans existed.
        ("plan_code", "VARCHAR(32) NULL"),
    )
    with conn.cursor() as cur:
        for name, definition in additions:
            try:
                cur.execute(f"ALTER TABLE licences ADD COLUMN `{name}` {definition}")
            except Exception as exc:  # duplicate column / permissions
                if "Duplicate column" not in str(exc) and "1060" not in str(exc):
                    raise


def _ensure_payment_columns(conn: Any) -> None:
    """Columns added to payments after it first shipped."""
    additions = (
        ("last_checked_at", "DATETIME(6) NULL"),
        ("check_count", "INT NOT NULL DEFAULT 0"),
        # The plan paid for, and the seats it gives a new licence.
        ("plan_code", "VARCHAR(32) NULL"),
        ("seats", "INT NULL"),
        # Where to send the activation code after the school pays.
        ("contact_email", "VARCHAR(255) NOT NULL DEFAULT ''"),
        # Whether the paying install presented a valid licence session. NULL
        # for older payments, where this was not recorded.
        ("had_session", "TINYINT(1) NULL"),
    )
    with conn.cursor() as cur:
        for name, definition in additions:
            try:
                cur.execute(f"ALTER TABLE payments ADD COLUMN `{name}` {definition}")
            except Exception as exc:  # duplicate column / permissions
                if "Duplicate column" not in str(exc) and "1060" not in str(exc):
                    raise


def _create_database_if_missing() -> None:
    """Create the database only when the app user cannot open it yet.

    Managed MySQL -- including the Docker entrypoint -- creates the database and
    grants the app user rights on that database alone. ``CREATE DATABASE`` would
    then be refused even though the database exists, so try connecting first and
    only ask for the privilege when the schema is genuinely absent.
    """
    try:
        with connection():
            return
    except pymysql.err.OperationalError as exc:
        if not exc.args or exc.args[0] != 1049:  # unknown database
            raise
    with connection(with_database=False) as conn:
        with conn.cursor() as cur:
            cur.execute(
                f"CREATE DATABASE IF NOT EXISTS `{settings.mysql_database}` "
                "DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
            )


def _ensure_device_columns(conn: Any) -> None:
    """Phones paired by QR code: their kind, and the computer that paired them."""
    additions = (
        ("kind", "VARCHAR(16) NOT NULL DEFAULT 'computer'"),
        ("paired_by", "CHAR(36) NULL"),
    )
    with conn.cursor() as cur:
        for name, definition in additions:
            try:
                cur.execute(
                    f"ALTER TABLE licence_devices ADD COLUMN `{name}` {definition}"
                )
            except Exception as exc:  # duplicate column / permissions
                if "Duplicate column" not in str(exc) and "1060" not in str(exc):
                    raise


def ensure_schema() -> bool:
    """Create the database, tables and migrations. Returns True on success."""
    if not enabled():
        return False
    try:
        _create_database_if_missing()
        with connection() as conn:
            with conn.cursor() as cur:
                for statement in SCHEMA_STATEMENTS:
                    cur.execute(statement)
            _migrate_sync_records(conn)
            _ensure_licence_columns(conn)
            _ensure_device_columns(conn)
            _ensure_payment_columns(conn)
            _ensure_school_columns(conn)
            _ensure_auth_columns(conn)
            _backfill_mirrors(conn)
            from app.sync import schema as sync_schema

            sync_schema.ensure(conn)
        log.info(
            "MySQL ready: %s@%s:%s/%s",
            settings.mysql_user,
            settings.mysql_host,
            settings.mysql_port,
            settings.mysql_database,
        )
        return True
    except Exception:  # pragma: no cover - network/credential errors
        log.exception("MySQL schema preparation failed")
        return False


def ping() -> bool:
    """Cheap liveness check used by the health endpoint."""
    if not enabled():
        return False
    try:
        with connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1")
                cur.fetchone()
        return True
    except Exception:
        return False


# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #


def remote_id(entity: str, record_id: str) -> int:
    """A stable positive integer the client can remember for a record.

    Keyed by entity + record id only: the same cloud record must present the
    same remote id to every installation that writes or reads it.

    Python's built-in ``hash`` is salted per process, so it must not be used
    for anything that is stored or compared across restarts.
    """
    material = f"{entity}:{record_id}".encode("utf-8")
    return zlib.crc32(material) % 1_000_000_000


def _to_naive_utc(value: datetime) -> datetime:
    if value.tzinfo is not None:
        value = value.astimezone(timezone.utc).replace(tzinfo=None)
    return value


def _aware(value: datetime | None) -> datetime | None:
    if value is None:
        return None
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


# --------------------------------------------------------------------------- #
# Sync store
# --------------------------------------------------------------------------- #


def find_record(
    entity: str, record_id: str
) -> dict[str, Any] | None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT operation, queued_at, remote_id, payload, install_id "
                "FROM sync_records "
                "WHERE entity=%s AND record_id=%s",
                (entity, record_id),
            )
            return cur.fetchone()


def replace_record(
    install_id: str,
    *,
    entity: str,
    record_id: str,
    operation: str,
    queued_at: datetime,
    payload: dict[str, Any] | None,
    school_code: str | None = None,
) -> int:
    rid = remote_id(entity, record_id)
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "REPLACE INTO sync_records "
                "(install_id, entity, record_id, operation, queued_at, remote_id, payload, school_code) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s, %s)",
                (
                    install_id,
                    entity,
                    record_id,
                    operation,
                    _to_naive_utc(queued_at),
                    rid,
                    json.dumps(payload) if payload is not None else None,
                    (school_code or "").strip() or None,
                ),
            )
    return rid


def delete_record(entity: str, record_id: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "DELETE FROM sync_records "
                "WHERE entity=%s AND record_id=%s",
                (entity, record_id),
            )


def pull_records(
    *,
    since: datetime | None,
    entities: Sequence[str] | None,
    limit: int,
    school_code: str | None = None,
) -> tuple[list[dict[str, Any]], bool, datetime | None]:
    """Return changed cloud rows (up to ``limit`` + 1), whether more remain,
    cursor.

    Inventory is still a shared cloud view. Accounts and roles are tenant
    data, so when ``school_code`` is supplied only rows stamped with that code
    are returned; rows written before scoping (NULL) stay hidden.

    Fetches one extra row so the caller can tell whether the client should come
    back for a second page without a second count query.
    """
    clauses: list[str] = []
    params: list[Any] = []
    if since is not None:
        clauses.append("queued_at > %s")
        params.append(_to_naive_utc(since))
    if entities:
        placeholders = ", ".join(["%s"] * len(entities))
        clauses.append(f"entity IN ({placeholders})")
        params.extend(entities)
    if school_code and school_code.strip():
        clauses.append(
            "(entity NOT IN ('users', 'roles') OR school_code = %s)"
        )
        params.append(school_code.strip())

    params.append(limit + 1)
    where = f"WHERE {' AND '.join(clauses)} " if clauses else ""
    sql = (
        "SELECT entity, record_id, operation, queued_at, payload "
        "FROM sync_records "
        f"{where}"
        "ORDER BY queued_at ASC LIMIT %s"
    )
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            rows = cur.fetchall()

    has_more = len(rows) > limit
    rows = rows[:limit]
    cursor: datetime | None = None
    for row in rows:
        stamp = _aware(row["queued_at"])
        cursor = stamp if cursor is None else max(cursor, stamp)
    return rows, has_more, cursor


# --------------------------------------------------------------------------- #
# Schools (used by the kontaa admin CLI)
# --------------------------------------------------------------------------- #


def list_schools() -> list[dict[str, Any]]:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT code, name, created_at FROM schools ORDER BY name")
            return list(cur.fetchall())


def upsert_school(code: str, name: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "REPLACE INTO schools (code, name, created_at) VALUES (%s, %s, %s)",
                (code.strip(), name.strip(), _to_naive_utc(now_utc())),
            )


def delete_school(code: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM schools WHERE code=%s", (code,))


# --------------------------------------------------------------------------- #
# Users (mirrored from synced account records)
# --------------------------------------------------------------------------- #


def upsert_user(
    source_install_id: str, data: dict[str, Any], school_code: str | None = None
) -> None:
    """Store an account as a real row instead of a JSON blob.

    ``data`` is the payload the app pushed (its keys mirror the app's local
    ``users`` table); ``record_id`` is the app-side user id.
    """
    record_id = str(data.get("id") or data.get("record_id") or "").strip()
    if not record_id:
        return
    # INSERT ... ON DUPLICATE KEY UPDATE, never REPLACE: a REPLACE deletes the
    # existing row first, which would wipe the server-authoritative auth
    # columns (password_hash, password_salt, deactivated_at). Those are owned by
    # the sign-in/admin path and must survive every sync push.
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                INSERT INTO users (
                    record_id, install_id, school_code, email, username,
                    full_name, role, phone, department, is_active,
                    must_change_password, last_login_at, synced_at
                ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                ON DUPLICATE KEY UPDATE
                    install_id           = VALUES(install_id),
                    school_code          = VALUES(school_code),
                    email                = VALUES(email),
                    username             = VALUES(username),
                    full_name            = VALUES(full_name),
                    role                 = VALUES(role),
                    phone                = VALUES(phone),
                    department           = VALUES(department),
                    is_active            = VALUES(is_active),
                    must_change_password = VALUES(must_change_password),
                    last_login_at        = VALUES(last_login_at),
                    synced_at            = VALUES(synced_at)
                """,
                (
                    record_id,
                    source_install_id,
                    (school_code or "").strip() or None,
                    str(data.get("email") or "").strip().lower(),
                    str(data.get("username") or "").strip(),
                    str(data.get("full_name") or "").strip(),
                    str(data.get("role_id") or data.get("role") or "").strip(),
                    str(data.get("phone") or "").strip(),
                    str(data.get("department") or "").strip(),
                    1 if data.get("is_active", 1) in (1, True, "1") else 0,
                    1 if data.get("must_change_password", 0) in (1, True, "1") else 0,
                    _parse_dt(data.get("last_login_at")),
                    _to_naive_utc(now_utc()),
                ),
            )


def delete_user(record_id: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM users WHERE record_id=%s", (record_id,))


def list_users() -> list[dict[str, Any]]:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT record_id, email, username, full_name, role, "
                "is_active, install_id, synced_at "
                "FROM users ORDER BY full_name"
            )
            return list(cur.fetchall())


def list_activations() -> list[dict[str, Any]]:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM activations ORDER BY issued_at DESC")
            return list(cur.fetchall())


# --------------------------------------------------------------------------- #
# Licences (used by the kontaa admin CLI and backend)
# --------------------------------------------------------------------------- #


def find_licence(licence_id: str) -> dict[str, Any] | None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT * FROM licences WHERE licence_id=%s",
                (licence_id,),
            )
            return cur.fetchone()


def list_licences() -> list[dict[str, Any]]:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM licences ORDER BY expires_at ASC")  # nosec B608
            return list(cur.fetchall())


def _parse_dt(value: Any) -> datetime | None:
    """Turn an ISO-8601 string (or datetime) into a naive UTC DATETIME value."""
    if value is None or isinstance(value, datetime):
        return _to_naive_utc(value) if value is not None else None
    text = str(value).strip().replace("Z", "+00:00")
    if not text:
        return None
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return _to_naive_utc(parsed)


def upsert_licence(licence_data: dict[str, Any]) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                INSERT INTO licences (
                    licence_id, school_code, school_name, plan, seats,
                    issued_at, expires_at, machine_id, issued_to, notes,
                    `key`, status, created_at, revoked_at, revoked_reason,
                    bound_install_id, bound_machine_id
                ) VALUES (
                    %s, %s, %s, %s, %s,
                    %s, %s, %s, %s, %s,
                    %s, %s, %s, %s, %s,
                    %s, %s
                )
                ON DUPLICATE KEY UPDATE
                    school_code      = VALUES(school_code),
                    school_name      = VALUES(school_name),
                    plan             = VALUES(plan),
                    seats            = VALUES(seats),
                    issued_at        = VALUES(issued_at),
                    expires_at       = VALUES(expires_at),
                    machine_id       = VALUES(machine_id),
                    issued_to        = VALUES(issued_to),
                    notes            = VALUES(notes),
                    `key`            = VALUES(`key`),
                    status           = VALUES(status),
                    revoked_at       = VALUES(revoked_at),
                    revoked_reason   = VALUES(revoked_reason),
                    bound_install_id = COALESCE(VALUES(bound_install_id), bound_install_id),
                    bound_machine_id = COALESCE(VALUES(bound_machine_id), bound_machine_id)
                """,
                (
                    licence_data.get("licenceId"),
                    licence_data.get("schoolCode"),
                    licence_data.get("schoolName"),
                    licence_data.get("plan"),
                    licence_data.get("seats"),
                    _parse_dt(licence_data.get("issuedAt")),
                    _parse_dt(licence_data.get("expiresAt")),
                    licence_data.get("machineId"),
                    licence_data.get("issuedTo"),
                    licence_data.get("notes"),
                    licence_data.get("key"),
                    licence_data.get("status", "active"),
                    _parse_dt(licence_data.get("createdAt")) or now_utc(),
                    _parse_dt(licence_data.get("revokedAt")),
                    licence_data.get("revokedReason"),
                    licence_data.get("boundInstallId"),
                    licence_data.get("boundMachineId"),
                ),
            )


def bind_licence_to_install(licence_id: str, install_id: str, machine_id: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE licences SET bound_install_id=%s, bound_machine_id=%s WHERE licence_id=%s",
                (install_id, machine_id, licence_id),
            )


# --------------------------------------------------------------------------- #
# Cloud sign-in: accounts, passwords and deactivation
# --------------------------------------------------------------------------- #

_USER_AUTH_COLUMNS = (
    "u.record_id, u.email, u.username, u.full_name, u.role, u.phone, "
    "u.department, u.school_code, u.is_active, u.must_change_password, "
    "u.password_hash, u.password_salt, u.deactivated_at, "
    "s.deactivated_at AS school_deactivated_at, s.name AS school_name"
)


def find_user_for_auth(identity: str) -> dict[str, Any] | None:
    """Resolve an account by email or username, with everything sign-in needs.

    ``school_deactivated_at`` is joined in so a single read decides whether the
    account is blocked (its own deactivation or its school's).
    """
    needle = identity.strip().lower()
    if not needle:
        return None
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                f"SELECT {_USER_AUTH_COLUMNS} FROM users u "
                "LEFT JOIN schools s ON s.code = u.school_code "
                "WHERE LOWER(u.email) = %s OR LOWER(u.username) = %s LIMIT 1",
                (needle, needle),
            )
            return cur.fetchone()


def find_user_by_id(record_id: str) -> dict[str, Any] | None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                f"SELECT {_USER_AUTH_COLUMNS} FROM users u "
                "LEFT JOIN schools s ON s.code = u.school_code "
                "WHERE u.record_id = %s LIMIT 1",
                (record_id,),
            )
            return cur.fetchone()


def account_exists(identity: str) -> tuple[bool, bool]:
    """``(exists, needs_password)`` for an email or username."""
    row = find_user_for_auth(identity)
    if row is None:
        return False, False
    return True, not bool(row.get("password_hash"))


def set_user_password(record_id: str, password_hash: str, salt: str) -> None:
    """Store a (re)set password and clear the must-change flag."""
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE users SET password_hash=%s, password_salt=%s, "
                "must_change_password=0 WHERE record_id=%s",
                (password_hash, salt, record_id),
            )


def touch_last_login(record_id: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE users SET last_login_at=%s WHERE record_id=%s",
                (_to_naive_utc(now_utc()), record_id),
            )


def set_school_deactivated(code: str, deactivated: bool) -> bool:
    """Flip a school's server-side block. Returns False if the school is absent."""
    stamp = _to_naive_utc(now_utc()) if deactivated else None
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE schools SET deactivated_at=%s WHERE code=%s",
                (stamp, code.strip()),
            )
            return cur.rowcount > 0


def set_user_deactivated(record_id: str, deactivated: bool) -> bool:
    """Flip one account's server-side block. Returns False if it is absent."""
    stamp = _to_naive_utc(now_utc()) if deactivated else None
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE users SET deactivated_at=%s WHERE record_id=%s",
                (stamp, record_id),
            )
            return cur.rowcount > 0


def school_deactivated(code: str) -> bool:
    """True when the school is switched off by an admin.

    A missing/empty code or an unknown school is treated as *not* blocked so a
    first-run or signed-up-but-not-yet-synced school is never locked out by a
    lookup miss; the only thing that blocks is an explicit admin deactivation.
    """
    needle = (code or "").strip()
    if not needle:
        return False
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT deactivated_at FROM schools WHERE code=%s LIMIT 1",
                (needle,),
            )
            row = cur.fetchone()
    return bool(row and row.get("deactivated_at") is not None)


def user_deactivated(record_id: str) -> bool:
    """True when this account (or its school) is switched off by an admin."""
    needle = (record_id or "").strip()
    if not needle:
        return False
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT u.deactivated_at, s.deactivated_at AS school_deactivated_at "
                "FROM users u LEFT JOIN schools s ON s.code = u.school_code "
                "WHERE u.record_id=%s LIMIT 1",
                (needle,),
            )
            row = cur.fetchone()
    if not row:
        return False
    return (
        row.get("deactivated_at") is not None
        or row.get("school_deactivated_at") is not None
    )


# --------------------------------------------------------------------------- #
# Session tokens (durable, so a restart does not sign everyone out)
# --------------------------------------------------------------------------- #


def create_auth_session(
    token: str,
    *,
    user_id: str,
    school_code: str | None,
    install_id: str,
    expires_at: datetime,
) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO auth_sessions "
                "(token, user_id, school_code, install_id, created_at, "
                "expires_at, last_used_at) VALUES (%s, %s, %s, %s, %s, %s, %s)",
                (
                    token,
                    user_id,
                    (school_code or "").strip() or None,
                    install_id or "",
                    _to_naive_utc(now_utc()),
                    _to_naive_utc(expires_at),
                    _to_naive_utc(now_utc()),
                ),
            )


def find_auth_session(token: str) -> dict[str, Any] | None:
    """Return a live session row, or None when it is missing or expired."""
    if not token:
        return None
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT token, user_id, school_code, install_id, expires_at "
                "FROM auth_sessions WHERE token=%s",
                (token,),
            )
            row = cur.fetchone()
    if row is None:
        return None
    expiry = _aware(row["expires_at"])
    if expiry is not None and now_utc() >= expiry:
        delete_auth_session(token)
        return None
    return row


def touch_auth_session(token: str, expires_at: datetime) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE auth_sessions SET last_used_at=%s, expires_at=%s "
                "WHERE token=%s",
                (_to_naive_utc(now_utc()), _to_naive_utc(expires_at), token),
            )


def delete_auth_session(token: str) -> None:
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM auth_sessions WHERE token=%s", (token,))


def delete_sessions_for_user(user_id: str) -> None:
    """Drop every session for an account — used when it is deactivated."""
    with connection() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM auth_sessions WHERE user_id=%s", (user_id,))

