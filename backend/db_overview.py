#!/usr/bin/env python3
"""db_overview — print what the cloud MySQL database currently holds.

Run it from the backend directory:

    python3 db_overview.py

Read-only: it never changes anything. It shows, in plain language:

  * every table with its row count
  * the accounts synced from the app (the ``users`` table)
  * schools registered by the app (the ``schools`` table)
  * licences and their activation bindings (the ``licences`` table)
  * which licences are activated on which device (the ``activations`` view)
  * the generic sync log per entity (the ``sync_records`` table)
"""

from __future__ import annotations

import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parent
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app import db  # noqa: E402


def _yes_no(value: object) -> str:
    return "yes" if value in (1, True) else "no"


def _when(value: object) -> str:
    return str(value)[:19] if value else "—"


def main() -> int:
    if not db.enabled():
        print("MySQL is not configured (MYSQL_* missing from .env).")
        return 1
    if not db.ping():
        print("MySQL is configured but unreachable.")
        return 1

    print("=" * 72)
    print("RSSMS cloud database overview")
    print("=" * 72)

    with db.connection() as conn:
        with conn.cursor() as cur:
            # ---------------------------------------------------- tables
            cur.execute("SHOW FULL TABLES")
            tables = cur.fetchall()
            print("\nTables")
            print("-" * 72)
            for row in tables:
                name = list(row.values())[0]
                kind = list(row.values())[1]
                if kind == "VIEW":
                    print(f"  {name:<24} (view)")
                    continue
                cur.execute(f"SELECT COUNT(*) AS n FROM `{name}`")  # table name from SHOW
                count = cur.fetchone()["n"]
                print(f"  {name:<24} {count:>6} rows")

            # ---------------------------------------------------- users
            print("\nAccounts synced from the app  (users)")
            print("-" * 72)
            cur.execute(
                "SELECT email, full_name, role, is_active, install_id, "
                "synced_at FROM users ORDER BY synced_at DESC"
            )
            users = cur.fetchall()
            if not users:
                print("  (none yet — accounts appear here when the app syncs)")
            for user in users:
                state = "active" if user["is_active"] in (1, True) else "inactive"
                print(
                    f"  {user['email']:<38} {user['full_name'][:22]:<22} "
                    f"{user['role']:<20} {state}"
                )
                print(
                    f"    from install {user['install_id'][:13]}… "
                    f"synced {_when(user['synced_at'])}"
                )

            # ---------------------------------------------------- schools
            print("\nSchools registered  (schools)")
            print("-" * 72)
            cur.execute("SELECT code, name, created_at FROM schools ORDER BY name")
            schools = cur.fetchall()
            if not schools:
                print("  (none yet)")
            for school in schools:
                print(f"  {school['code']:<14} {school['name']}")

            # ---------------------------------------------------- licences
            print("\nLicences issued  (licences)")
            print("-" * 72)
            cur.execute(
                "SELECT licence_id, school_code, plan, expires_at, status, "
                "bound_install_id FROM licences ORDER BY expires_at DESC"
            )
            licences = cur.fetchall()
            if not licences:
                print("  (none yet — issue one with kontaa_cli.py)")
            for lic in licences:
                bound = lic["bound_install_id"] or "not activated"
                print(
                    f"  {lic['licence_id']}  {lic['school_code']:<10} "
                    f"{lic['plan']:<9} expires {str(lic['expires_at'])[:10]}  "
                    f"{lic['status']}"
                )
                print(f"    activated on: {bound}")

            # ------------------------------------------------ activations
            print("\nActivations — licences bound to a device  (activations view)")
            print("-" * 72)
            cur.execute("SELECT * FROM activations ORDER BY issued_at DESC")
            activations = cur.fetchall()
            if not activations:
                print("  (no licence has been activated on a device yet)")
            for act in activations:
                print(
                    f"  {act['school_name']} ({act['school_code']})\n"
                    f"    licence {act['licence_id']}  plan {act['plan']}  "
                    f"{act['seats']} seats\n"
                    f"    device  {act['install_id']} / {act['machine_id']}"
                )

            # ------------------------------------------------- sync log
            print("\nSync log per entity  (sync_records)")
            print("-" * 72)
            cur.execute(
                "SELECT entity, COUNT(*) AS n, MAX(queued_at) AS last_at "
                "FROM sync_records GROUP BY entity ORDER BY entity"
            )
            entities = cur.fetchall()
            if not entities:
                print("  (empty)")
            for entity in entities:
                print(
                    f"  {entity['entity']:<16} {entity['n']:>4} records   "
                    f"last change {_when(entity['last_at'])}"
                )

    print("\n" + "=" * 72)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
