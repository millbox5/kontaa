# RSSMS Backend

A FastAPI server for the Rwandan Schools Stock Management System (RSSMS).

## What it is

This is the school-side API the Flutter client talks to: health, sync
push/pull, and licence validation. It is deliberately small and offline-first
friendly: the server is optional, and the client keeps working without it.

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
- `POST /api/v1/licence/validate` with `{ licenceKey, schoolCode, installId, machineId, appVersion }`
- `GET /api/v1/health` returning `{ reachable, version, time }`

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

The production and staging environments are expected to be backed by MySQL
using the DDL in `database/migrations/`. This backend's in-memory stores are
intended for development and demos only. In production you would replace
`app/services/sync_backend.py` and `app/services/licence_backend.py` with
implementations that talk to MySQL.
