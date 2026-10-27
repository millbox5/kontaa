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
    "users",
    "schools",
)


def truncate_tables(conn: Any) -> dict[str, int]:
    """Deletes every row in [TRUNCATABLE_TABLES] and reports the counts."""
    deleted: dict[str, int] = {}
    with conn.cursor() as cur:
        for table in TRUNCATABLE_TABLES:
            cur.execute(f"DELETE FROM `{table}`")
            deleted[table] = max(cur.rowcount, 0)
    return deleted


def truncate_system() -> dict[str, int]:
    """Empties the operational tables in a single transaction."""
    with db.transaction() as conn:
        return truncate_tables(conn)
