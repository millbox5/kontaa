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

## Docker

`docker-compose.yml` in this directory builds the API (`Dockerfile` here) and
adds MySQL 8. `deploy.env.example` lists every variable; the required ones are
marked and the stack refuses to start without them.

```bash
cp deploy.env.example .env      # fill in the required values
docker compose up -d --build
curl http://localhost:8000/health
```

Networking is deliberately simple: a plain `depends_on` (start order only, not
`condition: service_healthy`) and no database health check, because some
platforms treat a database that is still starting as a failed dependency. Both
containers use `restart: always`, and the API exits and retries until MySQL
answers, then creates its tables on first start. MySQL's root password is
generated inside the container, so only the application user's password is
configured. MySQL data lives in the `mysql-data` volume; published app builds
for `/api/v1/app/*` go in `releases/`, which is mounted at `/releases`.

Two settings trip people up:

- The variable is `ENVIRONMENT`, not `APP_ENV` — pydantic-settings maps field
  names, so `APP_ENV` is ignored.
- `LICENCE_SIGNING_KEY_PEM` must be the Ed25519 private key whose public half is
  bundled in the app (`assets/keys/public.pem`). Paste it as one line with `\n`
  between the PEM lines; the server normalises that form.

The admin panel reaches this API with `LICENCE_SERVER_URL` (public URL of this
stack) and `LICENCE_ADMIN_TOKEN` (same value as the API's).

## Production

The production and staging environments are backed by MySQL. Licensing tables
are created on startup from `app/db.py`; the sync backend remains in-memory and
is intended for development and demos only. In production, replace
`app/services/sync_backend.py` with a MySQL-backed implementation.
