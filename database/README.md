# RSSMS server database

MySQL 8.0+ schema for the Rwandan Schools Stock Management System, plus the
views and seeds the reporting and permission endpoints rely on.

The desktop app is offline-first: it writes to SQLite on the school's own
computer and synchronises to this database whenever the connection allows.
Nothing in the app blocks on the server being reachable.

## Layout

```
database/
├─ migrations/
│  ├─ 001_schema.sql      tables, foreign keys, check constraints, indexes
│  ├─ 002_seed_rbac.sql   permission catalogue, built-in roles, role grants
│  └─ 003_views.sql       reporting views
└─ README.md
```

## Applying migrations

Migrations are idempotent (`CREATE TABLE IF NOT EXISTS`, `ON DUPLICATE KEY
UPDATE`), so re-running a file is safe. Apply them in order:

```bash
for f in database/migrations/*.sql; do
  echo "applying $f"
  mysql -u rssms -p rssms < "$f"
done
```

`schema_migrations` records the highest applied version. A deployment script
should skip anything at or below it:

```sql
SELECT MAX(version) FROM schema_migrations;
```

For a fresh install, create the database first:

```sql
CREATE DATABASE rssms CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
```

## Design decisions worth knowing

**Client-generated UUID primary keys.** A storekeeper records a receipt while
the internet is down. The row needs a primary key *now*, not after a round trip,
so every synced table keys on a client `CHAR(36)` id. `remote_id` is a
server-side `BIGINT AUTO_INCREMENT` used for ordering and cheap joins.

**Soft deletes.** Deletes set `deleted_at` rather than removing the row. A hard
delete can never be replicated to a desktop that was switched off at the time,
and a stock ledger that cannot explain a vanished row is not audit-proof.

**`updated_at` is the delta cursor.** Every synced table indexes it, because
`GET /sync/pull?since=` is the hottest query in the system.

**`DECIMAL`, not `FLOAT`, for money.** Rounding drift in a stock valuation is an
audit finding. `unit_cost` is `DECIMAL(14,2)`.

**The database refuses fraudulent shapes, not just invalid ones.**
`ck_req_lines_approved` blocks approving more than was requested;
`ck_req_lines_issued` blocks issuing more than was approved;
`ck_movements_sign` allows a negative quantity only on an `adjustment`. These are
the classic stock-fraud patterns, so they are enforced below the application.

**`v_stock_levels` coalesces its sum.** `SUM()` over an item with no movements
is `NULL`, and `NULL <= reorder_level` is `NULL` rather than true — without
`COALESCE` the low-stock view would silently drop every never-moved item.

## Views

| View | Purpose |
| --- | --- |
| `v_stock_levels` | Quantity and value on hand, per item per store (includes never-moved items at 0) |
| `v_low_stock` | Items at or below their reorder level, for procurement |
| `v_user_permissions` | Flattened effective permissions, one row per user × permission |
| `v_requisition_progress` | Requisition headers with requested/approved/issued totals |
| `v_licence_state` | Licence with `days_remaining` and a derived state |

## Keeping the permission catalogue in sync

`002_seed_rbac.sql` and `lib/domain/rbac/permissions.dart` each carry a copy of
the permission catalogue and the role→permission matrix. They must not drift: a
drift means the app offers a button the API then refuses.

`test/domain/rbac_consistency_test.dart` parses this seed file and asserts it
matches the Dart matrix exactly, so drift fails the build. **When you add a
permission, change both files in the same commit.**

## HTTP API contract

The desktop syncs against these endpoints. All requests are JSON, all
timestamps are ISO-8601 UTC.

### `GET /api/v1/health`

```json
{ "version": "1.0.0", "time": "2026-10-16T08:00:00Z" }
```

Used to decide whether a sync run can start, and to record the server version on
the Sync Health screen.

### `POST /api/v1/licence/activate`

```json
{
  "licenceKey": "<base64url(payload)>.<base64url(hmac)>",
  "schoolCode": "RW-001",
  "installId": "b1f2...",
  "machineId": "9c4d...",
  "appVersion": "1.0.0"
}
```

`200`:

```json
{
  "status": "active",
  "nonce": "opaque-validation-token",
  "graceDays": 14,
  "message": "Licence valid until 2027-10-16."
}
```

`409` when the key is already activated on another machine, `403` when it has
been revoked, `410` when it has expired. The client can work fully offline in
between, so an unreachable server must never block a licensed school.

### `POST /api/v1/sync/push`

```json
{
  "installId": "b1f2...",
  "records": [
    { "entity": "stock_movements", "id": "uuid", "operation": "create",
      "updatedAt": "2026-10-16T07:10:00Z", "payload": { } }
  ]
}
```

`200`:

```json
{
  "results": [
    { "entity": "stock_movements", "id": "uuid", "status": "accepted",
      "remoteId": 4211, "serverUpdatedAt": "2026-10-16T07:10:02Z" }
  ],
  "serverVersion": "1.0.0"
}
```

`status` is one of `accepted`, `conflict` (with the server's `payload`),
`rejected` (with a `reason`). A `rejected` record is terminal — the client marks
it failed and surfaces it on the Sync Health screen rather than retrying forever.

### `GET /api/v1/sync/pull?since=<iso>&limit=500`

```json
{
  "records": { "items": [ ], "stock_movements": [ ] },
  "cursor": "2026-10-16T07:10:02Z",
  "serverVersion": "1.0.0"
}
```

`cursor` is echoed back on the next pull. The client stores it in `sync_meta`
under `sync.pull_cursor`.

## Operations

**Revoking a licence** — set `licences.status = 'revoked'` and
`revoked_at = UTC_TIMESTAMP()`. The next activation check fails; an offline
desktop keeps working until its next successful validation or expiry, which is
the intended trade-off.

**Detecting a shared key** — `licence_activations` has one row per
install × key. A key with activations across two `school_code` values is being
passed around:

```sql
SELECT licence_id, COUNT(DISTINCT school_code) AS schools
FROM licence_activations
GROUP BY licence_id
HAVING schools > 1;
```

**Finding sync failures for a school** — `sync_rejections` holds every record
the server refused, with the payload that caused it.
