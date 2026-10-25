# RSSMS Backend

A FastAPI server for the Rwandan Schools Stock Management System (RSSMS).

## What it is

This is the school-side API the Flutter client talks to: health, sync
push/pull, and licensing. It is deliberately small and offline-first friendly:
sync is optional, and the client keeps reading without it. New licences are
server-managed; legacy offline keys still validate.

## Layout

- `backend/app/` — the application package.
- `backend/app/main.py` — ASGI entrypoint.
- `backend/app/api/` — routers for health, sync, and licence.
- `backend/app/services/` — in-memory sync/licence backends.
- `backend/app/models/` — shared wire schemas, kept compatible with the Dart
  client's expectations.
- `backend/app/backend.py` — thin service layer the routers call.
- `backend/requirements.txt` — pinned dependencies.
- `backend/.env.example` — sample runtime configuration.

## Wire compatibility

The client and server must agree on:

- `POST /api/v1/sync/push` with `{ installId, protocolVersion, appVersion, records[] }`
- `GET /api/v1/sync/pull` with query params `installId`, `since`, `entities`, `limit`
- `POST /api/v1/licence/activate` with `{ code, deviceFingerprint, machineId, deviceName, installId, appVersion }`
- `POST /api/v1/licence/heartbeat` with `{ refreshToken, deviceFingerprint, machineId, appVersion }`
- `POST /api/v1/licence/validate` with `{ licenceKey, schoolCode, installId, machineId, appVersion }` (legacy)
- `GET /api/v1/health` returning `{ reachable, version, time }`

The admin routes under `/api/v1/admin/licences` issue codes and manage seats,
devices, suspension, extension and revocation. They require
`X-Admin-Token: $LICENCE_ADMIN_TOKEN`; leave that setting empty to disable
them. See `LICENSE.md` for the activation model and `backend/.env.example` for
signing keys, code pepper and heartbeat policy.

Wherever the Dart code already parses a JSON shape, this backend mirrors it
exactly so the two ends keep working together without a coordinated release.

## Development

```bash
cd rssms/backend
python -m venv .venv
. .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload --host 127.0.0.1 --port 8080
```

With the server running, the Flutter client in `development` mode points at
`http://localhost:8080` and can push/pull against the in-memory backend.

## Production

The production and staging environments are backed by MySQL. Licensing tables
are created on startup from `app/db.py`; the sync backend remains in-memory and
is intended for development and demos only. In production, replace
`app/services/sync_backend.py` with a MySQL-backed implementation.
