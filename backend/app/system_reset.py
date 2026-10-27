"""Clearing every row the system stores for schools.

Meant for the moment before a deployment goes live: test schools, test
licences, test payments and the stock records they created all have to go. The
operation is a plain DELETE inside one transaction, so a failure part-way
leaves the database as it was instead of half-empty.

Configuration that makes the product work is deliberately kept:

* ``plans`` — prices and seat counts the payment page charges;
* app releases — they are files on disk, not rows;
* PocketBase superusers and backups — see admin/src/lib/system.ts.
"""

from __future__ import annotations

import logging
from typing import Any

from app import db

log = logging.getLogger("rssms.system")

#: Parents last, so a future foreign key never blocks a delete. There are none
#: today; keeping the order right means adding one will not quietly break this.
#: ``sync_records_bak`` is the copy an older schema migration left behind, and
#: it still holds the same school data as ``sync_records``.
TRUNCATABLE_TABLES: tuple[str, ...] = (
    "licence_codes",
    "licence_devices",
    "licence_pairings",
    "licence_sessions",
    "licence_events",
    "licence_token_jti",
    "licences",
    "payments",
    "coupons",
    "sync_records",
    "sync_records_bak",
    "users",
    "schools",
)


def _existing_tables(conn: Any) -> set[str]:
    """The tables this user can see, so an older deployment's missing table is skipped."""
    with conn.cursor() as cur:
        cur.execute(
            "SELECT table_name AS name FROM information_schema.tables "
            "WHERE table_schema = DATABASE()"
        )
        return {str(row["name"]) for row in cur.fetchall()}


def truncate_tables(conn: Any) -> dict[str, int]:
    """Deletes every row in [TRUNCATABLE_TABLES] that exists, with counts."""
    present = _existing_tables(conn)
    deleted: dict[str, int] = {}
    with conn.cursor() as cur:
        for table in TRUNCATABLE_TABLES:
            if table not in present:
                continue
            cur.execute(f"DELETE FROM `{table}`")
            deleted[table] = max(cur.rowcount, 0)
    return deleted


def truncate_system() -> dict[str, int]:
    """Empties the operational tables in a single transaction."""
    with db.transaction() as conn:
        return truncate_tables(conn)
