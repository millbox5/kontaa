# LAN Host / Client Mode

How one copy of RSSMS on a host PC serves several clients on the same network,
with no internet and no cloud.

> Status: **design complete, not yet implemented.** The licence system
> described in `LICENSE.md` is built and verified; this is the next piece.

## Why

A school often has one decent PC in the office and a few older machines, or a
single till that several people share the data from. Today each machine keeps
its own database, so stock counted in one place is invisible in another.

LAN mode makes the host PC the single source of truth. Clients read and write
over the local network. No internet is required, and nothing leaves the
building.

## The shape

```
   ┌────────────── host PC ──────────────┐
   │  RSSMS (normal, owns the SQLite db) │
   │  └─ LAN server  :8765               │
   │     └─ same 11 DAOs, same schema    │
   └─────────────────────────────────────┘
              ▲            ▲
              │ HTTP       │ HTTP
        ┌─────┴───┐   ┌────┴────┐
        │ client 1│   │ client 2│   RSSMS, no local writes
        └─────────┘   └─────────┘
```

Clients are full copies of the app. The only difference is that they are
configured to talk to a host URL instead of their own database.

## Scope

The whole data layer, not a subset. All 11 DAOs:

| DAO | Table(s) |
| --- | --- |
| `school_dao` | `school`, `install_identity` |
| `user_dao` | `users`, `roles` |
| `inventory_dao` | `categories`, `stores`, `items` |
| `supplier_dao` | `suppliers` |
| `movement_dao` | `stock_movements` |
| `requisition_dao` | `requisitions`, `requisition_lines` |
| `stock_take_dao` | `stock_takes`, `stock_take_lines` |
| `licence_dao` | `licences` |
| `audit_dao` | `audit_logs` |
| `sync_dao` | `sync_records` |
| `base_dao` | every table above (shared CRUD) |

## The trick: one bridge, not twenty-two

Every DAO already extends a common abstract class:

```dart
abstract class BaseDao<T extends SyncableEntity> implements SyncTarget {
  Future<void> save(T entity, {DatabaseExecutor? executor});
  Future<void> saveAll(Iterable<T> entities, {DatabaseExecutor? executor});
  Future<void> softDelete(String id, {DatabaseExecutor? executor});
  Future<void> restore(String id);
  Future<T?> findById(String id, {bool includeDeleted = false});
  Future<T?> findOneBy({required String column, required Object? value, ...});
  Future<List<T>> findAll({...});
  Future<int> count({String? where, List<Object?>? whereArgs});
  Future<void> applyRemote(Map<String, Object?> row, {DatabaseExecutor? executor});
  Future<void> markSynced(String id, {int? remoteId});
  Future<LocalRecordState?> localState(String id);
}
```

So the work splits into **one** generic host router and **one** generic remote
datasource, driven by a registry, instead of 11 hand-written pairs each.

### Host: table registry

```dart
/// Maps a URL table segment to the DAO that owns it.
class LanTableRegistry {
  LanTableRegistry(this.data);
  final AppData data;

  Map<String, BaseDao<dynamic>> get all => {
    'schools':            data.school,
    'users':              data.users,
    'roles':              data.users,      // roles share the user DAO
    'categories':         data.inventory,
    'stores':             data.inventory,
    'items':              data.inventory,
    'suppliers':          data.suppliers,
    'stock_movements':    data.movements,
    'requisitions':       data.requisitions,
    'requisition_lines':  data.requisitions,
    'stock_takes':        data.stockTakes,
    'stock_take_lines':   data.stockTakes,
    'licences':           data.licences,
    'audit_logs':         data.audit,
    'sync_records':       data.sync,
  };
}
```

### Host: endpoints

One router, every table:

| Method | Path | Maps to |
| --- | --- | --- |
| `GET` | `/api/lan/v1/ping` | health + schema version |
| `GET` | `/api/lan/v1/{table}` | `findAll(...)` |
| `GET` | `/api/lan/v1/{table}/{id}` | `findById(id)` |
| `POST` | `/api/lan/v1/{table}/{id}` | `applyRemote(row)` |
| `POST` | `/api/lan/v1/{table}/{id}/delete` | `softDelete(id)` |
| `POST` | `/api/lan/v1/{table}/{id}/restore` | `restore(id)` |
| `POST` | `/api/lan/v1/{table}/bulk` | `applyRemote` in one transaction |

Responses are JSON:

```json
{ "ok": true, "rows": [ { "id": "…", "…": "…" } ] }
{ "ok": false, "error": "No such table: stok" }
```

### Client: remote datasource

One class implementing the same shape over `dio`, backed by the host URL:

```dart
class LanRemoteDataSource extends BaseDao<SyncableEntity> { … }
```

It overrides the `BaseDao` methods to make HTTP calls and never touches
SQLite. Swapping it in for the local DAOs is a single injection point.

### Where writes go

Every write through the host is applied to the host's real database inside a
transaction, so all clients see it immediately. Clients keep no local copy of
shared tables — the host is the truth.

A client that cannot reach the host must **not** silently write to its own
database; that would fork the data. It shows the unreachable banner and
refuses the write.

## Configuration

Settings → Network:

| Field | Meaning |
| --- | --- |
| Mode | `Standalone` (own database) or `Client` |
| Host address | e.g. `192.168.1.20` |
| Port | default `8765` |
| Status | live reachability check |

Stored in `app_settings`. Onboarding gains a step, **"Where will data live?"**
— *This computer* or *Another computer on the network* — before school
details.

## Security

The LAN is assumed to be a trusted school network, like a shared printer. That
is stated plainly rather than implied:

- No encryption on the local network (HTTP, not HTTPS).
- No authentication beyond an optional shared PIN set on the host.
- Anyone on the network who can reach the port can read the data.

A shared PIN is the minimum viable guard and is worth shipping; TLS on a LAN
is not, because there is no certificate authority to trust inside a school.

## What is deliberately out of scope

- **Internet sync / cloud.** LAN mode is local only.
- **Offline queues on clients.** A client with no host has no data; it does
  not accumulate changes to replay.
- **Multi-host.** One host per school. Two hosts would need real conflict
  resolution, which is a different product.
- **Automatic discovery.** Clients are given an address by hand. mDNS would
  be a nice addition later; it is not needed to ship.

## Implementation order

1. `LanTableRegistry` + host shelf server, driven by the registry.
2. Host endpoint tests against a scratch database.
3. `LanRemoteDataSource` implementing the `BaseDao` shape over HTTP.
4. Injection point: choose local or remote DAOs from `app_settings.mode`.
5. Settings → Network block, with a live reachability check.
6. Onboarding "Where will data live?" step.
7. Unreachable-host banner, and refusal to write while offline.

Steps 1–3 are the bulk. Steps 4–7 are small and mostly UI.

## Host startup

The host is not a separate program. The same RSSMS app starts a shelf server
in a background isolate when LAN hosting is switched on, so the host PC keeps
a normal working copy of the app while serving the others.

```bash
# For development, the server can also be run on its own:
dart run tool/lan_server.dart --db ~/.local/share/com.example.rssms/rssms.db --port 8765
```
