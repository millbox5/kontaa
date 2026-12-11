"""Relational tables for the synced entities (the PocketBase collections).

Every table is keyed by the app's own UUID (``id``) — the value PocketBase kept
in ``client_id`` — so relations store other rows' UUIDs directly and no id
translation is needed. Tables are deliberately permissive (no CHECK
constraints, relations are plain CHAR(36) without hard foreign keys) so the
server accepts exactly what PocketBase accepted; the sync engine does the
validation PocketBase's hooks did. ``updated`` is a server timestamp set on
every write and is the delta-pull cursor.
"""

from __future__ import annotations

import logging
from typing import Any

log = logging.getLogger("rssms.sync.schema")

# A short common tail every synced table shares.
_COMMON = (
    "school_code VARCHAR(64) NOT NULL DEFAULT '', "
    "created_at  VARCHAR(64) NOT NULL DEFAULT '', "
    "updated_at  VARCHAR(64) NOT NULL DEFAULT '', "
    "deleted_at  VARCHAR(64) NULL, "
    "updated     DATETIME(6) NOT NULL"
)

_TABLES: tuple[str, ...] = (
    f"""
    CREATE TABLE IF NOT EXISTS roles (
        id          CHAR(36)     NOT NULL,
        code        VARCHAR(64)  NOT NULL DEFAULT '',
        name        VARCHAR(96)  NOT NULL DEFAULT '',
        description VARCHAR(255) NOT NULL DEFAULT '',
        is_system   TINYINT(1)   NOT NULL DEFAULT 0,
        permissions LONGTEXT     NULL,
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_roles_code (school_code, code),
        KEY idx_roles_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS categories (
        id          CHAR(36)     NOT NULL,
        code        VARCHAR(64)  NOT NULL DEFAULT '',
        name        VARCHAR(191) NOT NULL DEFAULT '',
        description VARCHAR(500) NOT NULL DEFAULT '',
        icon_name   VARCHAR(64)  NOT NULL DEFAULT '',
        is_active   TINYINT(1)   NOT NULL DEFAULT 1,
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_categories_code (school_code, code),
        KEY idx_categories_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS departments (
        id                 CHAR(36)     NOT NULL,
        code               VARCHAR(64)  NOT NULL DEFAULT '',
        name               VARCHAR(191) NOT NULL DEFAULT '',
        description        VARCHAR(500) NOT NULL DEFAULT '',
        approvals_required INT          NOT NULL DEFAULT 0,
        max_approvers      INT          NOT NULL DEFAULT 5,
        is_active          TINYINT(1)   NOT NULL DEFAULT 1,
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_departments_code (school_code, code),
        KEY idx_departments_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS stores (
        id         CHAR(36)     NOT NULL,
        code       VARCHAR(64)  NOT NULL DEFAULT '',
        name       VARCHAR(191) NOT NULL DEFAULT '',
        location   VARCHAR(191) NOT NULL DEFAULT '',
        custodian  VARCHAR(191) NOT NULL DEFAULT '',
        is_default TINYINT(1)   NOT NULL DEFAULT 0,
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_stores_code (school_code, code),
        KEY idx_stores_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS suppliers (
        id             CHAR(36)     NOT NULL,
        code           VARCHAR(64)  NOT NULL DEFAULT '',
        name           VARCHAR(191) NOT NULL DEFAULT '',
        tin            VARCHAR(64)  NOT NULL DEFAULT '',
        contact_person VARCHAR(191) NOT NULL DEFAULT '',
        phone          VARCHAR(32)  NOT NULL DEFAULT '',
        email          VARCHAR(191) NOT NULL DEFAULT '',
        address        VARCHAR(255) NOT NULL DEFAULT '',
        category       VARCHAR(96)  NOT NULL DEFAULT '',
        is_active      TINYINT(1)   NOT NULL DEFAULT 1,
        notes          VARCHAR(500) NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_suppliers_code (school_code, code),
        KEY idx_suppliers_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS items (
        id               CHAR(36)      NOT NULL,
        category_id      CHAR(36)      NOT NULL DEFAULT '',
        supplier_id      CHAR(36)      NOT NULL DEFAULT '',
        department_id    CHAR(36)      NOT NULL DEFAULT '',
        code             VARCHAR(64)   NOT NULL DEFAULT '',
        name             VARCHAR(191)  NOT NULL DEFAULT '',
        description      VARCHAR(500)  NOT NULL DEFAULT '',
        barcode          VARCHAR(64)   NOT NULL DEFAULT '',
        unit             VARCHAR(32)   NOT NULL DEFAULT 'piece',
        reorder_level    INT           NOT NULL DEFAULT 0,
        reorder_quantity INT           NOT NULL DEFAULT 0,
        unit_cost        DECIMAL(14,2) NOT NULL DEFAULT 0.00,
        is_active        TINYINT(1)    NOT NULL DEFAULT 1,
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_items_code (school_code, code),
        KEY idx_items_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS department_approvers (
        id            VARCHAR(64)  NOT NULL,
        department_id CHAR(36)     NOT NULL DEFAULT '',
        user_id       CHAR(36)     NOT NULL DEFAULT '',
        user_local    VARCHAR(64)  NOT NULL DEFAULT '',
        position      INT          NOT NULL DEFAULT 0,
        assigned_by   CHAR(36)     NOT NULL DEFAULT '',
        sign_label    VARCHAR(64)  NOT NULL DEFAULT '',
        title         VARCHAR(96)  NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        KEY idx_dept_approvers_dept (department_id),
        KEY idx_dept_approvers_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS requisitions (
        id                     CHAR(36)     NOT NULL,
        code                   VARCHAR(64)  NOT NULL DEFAULT '',
        department             VARCHAR(96)  NOT NULL DEFAULT '',
        department_id          CHAR(36)     NOT NULL DEFAULT '',
        requested_by           CHAR(36)     NOT NULL DEFAULT '',
        requested_at           VARCHAR(64)  NOT NULL DEFAULT '',
        status                 VARCHAR(32)  NOT NULL DEFAULT 'draft',
        purpose                VARCHAR(500) NOT NULL DEFAULT '',
        store_id               CHAR(36)     NOT NULL DEFAULT '',
        approved_by            CHAR(36)     NOT NULL DEFAULT '',
        approved_at            VARCHAR(64)  NOT NULL DEFAULT '',
        rejection_reason       VARCHAR(500) NOT NULL DEFAULT '',
        fulfilled_at           VARCHAR(64)  NOT NULL DEFAULT '',
        fulfilled_by           CHAR(36)     NOT NULL DEFAULT '',
        approver_ids           LONGTEXT     NULL,
        approvals_required     INT          NOT NULL DEFAULT 0,
        ready_at               VARCHAR(64)  NOT NULL DEFAULT '',
        override_by            CHAR(36)     NOT NULL DEFAULT '',
        override_reason        VARCHAR(500) NOT NULL DEFAULT '',
        issued_without_approval TINYINT(1)  NOT NULL DEFAULT 0,
        stock_flag             VARCHAR(32)  NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_requisitions_code (school_code, code),
        KEY idx_requisitions_pull (school_code, updated),
        KEY idx_requisitions_requester (requested_by)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS requisition_lines (
        id                 CHAR(36)     NOT NULL,
        requisition_id     CHAR(36)     NOT NULL DEFAULT '',
        item_id            CHAR(36)     NOT NULL DEFAULT '',
        quantity_requested INT          NOT NULL DEFAULT 0,
        quantity_approved  INT          NOT NULL DEFAULT 0,
        quantity_issued    INT          NOT NULL DEFAULT 0,
        note               VARCHAR(500) NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        KEY idx_req_lines_req (requisition_id),
        KEY idx_req_lines_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS requisition_approvals (
        id             VARCHAR(64)  NOT NULL,
        requisition_id CHAR(36)     NOT NULL DEFAULT '',
        approver       CHAR(36)     NOT NULL DEFAULT '',
        approver_local VARCHAR(64)  NOT NULL DEFAULT '',
        decision       VARCHAR(16)  NOT NULL DEFAULT '',
        comment        VARCHAR(500) NOT NULL DEFAULT '',
        line_quantities LONGTEXT    NULL,
        decided_at     VARCHAR(64)  NOT NULL DEFAULT '',
        received_at    VARCHAR(64)  NOT NULL DEFAULT '',
        superseded     TINYINT(1)   NOT NULL DEFAULT 0,
        {_COMMON},
        PRIMARY KEY (id),
        KEY idx_req_approvals_req (requisition_id),
        KEY idx_req_approvals_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS stock_takes (
        id           CHAR(36)     NOT NULL,
        code         VARCHAR(64)  NOT NULL DEFAULT '',
        store_id     CHAR(36)     NOT NULL DEFAULT '',
        taken_at     VARCHAR(64)  NOT NULL DEFAULT '',
        created_by   CHAR(36)     NOT NULL DEFAULT '',
        status       VARCHAR(32)  NOT NULL DEFAULT 'draft',
        note         VARCHAR(500) NOT NULL DEFAULT '',
        completed_at VARCHAR(64)  NOT NULL DEFAULT '',
        completed_by CHAR(36)     NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        UNIQUE KEY uq_stock_takes_code (school_code, code),
        KEY idx_stock_takes_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS stock_take_lines (
        id               CHAR(36)     NOT NULL,
        stock_take_id    CHAR(36)     NOT NULL DEFAULT '',
        item_id          CHAR(36)     NOT NULL DEFAULT '',
        system_quantity  INT          NOT NULL DEFAULT 0,
        counted_quantity INT          NOT NULL DEFAULT 0,
        note             VARCHAR(500) NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        KEY idx_take_lines_take (stock_take_id),
        KEY idx_take_lines_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    f"""
    CREATE TABLE IF NOT EXISTS stock_movements (
        id                   CHAR(36)      NOT NULL,
        item_id              CHAR(36)      NOT NULL DEFAULT '',
        store_id             CHAR(36)      NOT NULL DEFAULT '',
        type                 VARCHAR(32)   NOT NULL DEFAULT 'adjustment',
        quantity             INT           NOT NULL DEFAULT 0,
        unit_cost            DECIMAL(14,2) NOT NULL DEFAULT 0.00,
        occurred_at          VARCHAR(64)   NOT NULL DEFAULT '',
        reference            VARCHAR(96)   NOT NULL DEFAULT '',
        lot_number           VARCHAR(96)   NOT NULL DEFAULT '',
        supplier_id          CHAR(36)      NOT NULL DEFAULT '',
        requisition_id       CHAR(36)      NOT NULL DEFAULT '',
        destination_store_id CHAR(36)      NOT NULL DEFAULT '',
        note                 VARCHAR(500)  NOT NULL DEFAULT '',
        created_by           CHAR(36)      NOT NULL DEFAULT '',
        approved_by          CHAR(36)      NOT NULL DEFAULT '',
        approved_at          VARCHAR(64)   NOT NULL DEFAULT '',
        {_COMMON},
        PRIMARY KEY (id),
        KEY idx_movements_item_store (item_id, store_id),
        KEY idx_movements_pull (school_code, updated)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    # Seat sessions (the X-Kontaa-Session device rows). Distinct from
    # auth_sessions, which carries the bearer token.
    """
    CREATE TABLE IF NOT EXISTS user_sessions (
        id             CHAR(36)     NOT NULL,
        user_id        VARCHAR(64)  NOT NULL,
        school_code    VARCHAR(64)  NOT NULL DEFAULT '',
        install_id     VARCHAR(64)  NOT NULL DEFAULT '',
        device_label   VARCHAR(96)  NOT NULL DEFAULT '',
        app_version    VARCHAR(32)  NOT NULL DEFAULT '',
        started_at     VARCHAR(64)  NOT NULL DEFAULT '',
        last_seen_at   VARCHAR(64)  NOT NULL DEFAULT '',
        presence_at    VARCHAR(64)  NOT NULL DEFAULT '',
        revoked_at     VARCHAR(64)  NOT NULL DEFAULT '',
        revoked_reason VARCHAR(255) NOT NULL DEFAULT '',
        created_at     DATETIME(6)  NOT NULL,
        PRIMARY KEY (id),
        KEY idx_user_sessions_user (user_id, revoked_at),
        KEY idx_user_sessions_school (school_code, revoked_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    # When two offline installs mint the same master-data `code`, the second
    # push is merged into the first install's row (dedup by (school,code)). This
    # maps the losing install's UUID to the surviving canonical id so that
    # install's later relations still resolve.
    """
    CREATE TABLE IF NOT EXISTS sync_aliases (
        entity       VARCHAR(64) NOT NULL,
        alias_id     CHAR(36)    NOT NULL,
        canonical_id CHAR(36)    NOT NULL,
        school_code  VARCHAR(64) NOT NULL DEFAULT '',
        created_at   DATETIME(6) NOT NULL,
        PRIMARY KEY (entity, alias_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
    """
    CREATE TABLE IF NOT EXISTS sync_devices (
        id           CHAR(36)     NOT NULL,
        school_code  VARCHAR(64)  NOT NULL DEFAULT '',
        install_id   VARCHAR(64)  NOT NULL,
        machine_id   VARCHAR(128) NOT NULL DEFAULT '',
        device_label VARCHAR(96)  NOT NULL DEFAULT '',
        app_version  VARCHAR(32)  NOT NULL DEFAULT '',
        last_seen_at VARCHAR(64)  NOT NULL DEFAULT '',
        last_pull_at VARCHAR(64)  NOT NULL DEFAULT '',
        created_at   VARCHAR(64)  NOT NULL DEFAULT '',
        PRIMARY KEY (id),
        UNIQUE KEY uq_sync_devices_install (school_code, install_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    """,
)

# Extra columns the `users` mirror table needs to double as the auth + sync
# account record. (Base users table and password/deactivation columns are
# created in app/db.py.)
_USER_COLUMNS = (
    ("status", "VARCHAR(16) NOT NULL DEFAULT 'active'"),
    ("verified", "TINYINT(1) NOT NULL DEFAULT 0"),
    ("signature", "LONGTEXT NULL"),
    ("job_title", "VARCHAR(96) NOT NULL DEFAULT ''"),
    ("permissions", "LONGTEXT NULL"),
    ("allow_multiple_sessions", "TINYINT(1) NOT NULL DEFAULT 0"),
    ("created_at", "VARCHAR(64) NOT NULL DEFAULT ''"),
    ("updated_at", "VARCHAR(64) NOT NULL DEFAULT ''"),
    ("deleted_at", "VARCHAR(64) NULL"),
    ("updated", "DATETIME(6) NULL"),
    ("client_id", "VARCHAR(64) NOT NULL DEFAULT ''"),
)

# Extra columns the `schools` table needs for the printed letterhead.
_SCHOOL_COLUMNS = (
    ("logo", "LONGTEXT NULL"),
    ("district", "VARCHAR(96) NOT NULL DEFAULT ''"),
    ("sector", "VARCHAR(96) NOT NULL DEFAULT ''"),
    ("cell", "VARCHAR(96) NOT NULL DEFAULT ''"),
    ("village", "VARCHAR(96) NOT NULL DEFAULT ''"),
    ("phone", "VARCHAR(32) NOT NULL DEFAULT ''"),
    ("email", "VARCHAR(191) NOT NULL DEFAULT ''"),
    ("updated", "DATETIME(6) NULL"),
)


def ensure(conn: Any) -> None:
    """Create the synced-entity tables and extend users/schools. Idempotent."""
    with conn.cursor() as cur:
        for statement in _TABLES:
            cur.execute(statement)
        for name, definition in _USER_COLUMNS:
            _add_column(cur, "users", name, definition)
        for name, definition in _SCHOOL_COLUMNS:
            _add_column(cur, "schools", name, definition)
        _add_column(cur, "user_sessions", "presence_at", "VARCHAR(64) NOT NULL DEFAULT ''")
        # Pull indexes on users/schools (synced entities too).
        _add_index(cur, "users", "idx_users_pull", "(school_code, updated)")
        _add_index(cur, "schools", "idx_schools_pull", "(updated)")


def _add_column(cur: Any, table: str, name: str, definition: str) -> None:
    try:
        cur.execute(f"ALTER TABLE `{table}` ADD COLUMN `{name}` {definition}")
    except Exception as exc:  # duplicate column / permissions
        if "Duplicate column" not in str(exc) and "1060" not in str(exc):
            raise


def _add_index(cur: Any, table: str, name: str, columns: str) -> None:
    try:
        cur.execute(f"ALTER TABLE `{table}` ADD KEY `{name}` {columns}")
    except Exception as exc:  # duplicate key
        if "Duplicate key name" not in str(exc) and "1061" not in str(exc):
            raise
