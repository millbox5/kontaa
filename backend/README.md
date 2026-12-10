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
- `POST /api/v1/licence/checkin` with `{ schoolCode, installId, machineId, deviceLabel, appVersion, kind, userId }` and `Authorization: Bearer <PocketBase token>` (1.7+; no code)
- `POST /api/v1/licence/activate` with `{ code, deviceFingerprint, machineId, deviceName, installId, appVersion }` (legacy)
- `POST /api/v1/licence/heartbeat` with `{ refreshToken, deviceFingerprint, machineId, appVersion }`
- `POST /api/v1/licence/validate` with `{ licenceKey, schoolCode, installId, machineId, appVersion }` (legacy)
- `GET /api/v1/health` returning `{ reachable, version, time }`

The admin routes under `/api/v1/admin/licences` issue codes and manage seats,
devices, suspension, extension and revocation. They require
`X-Admin-Token: $LICENCE_ADMIN_TOKEN`; leave that setting empty to disable
them. See `LICENSE.md` for the activation model and `backend/.env.example` for
signing keys, code pepper and heartbeat policy.

## Requisition fulfillment

The server accepts linked issue/transfer movements and issued-quantity updates
only after a requisition is approved, unless the signed-in user has
`requisitions.bypass`. Issued quantities must match recorded movements and stay
within the approved amount. The client syncs approvals before movements and
issued line updates after movements, so processing starts only when the full
approval chain is complete.

### Activation switch (PocketBase, 1.7+)

The app no longer asks a school to type a key. It signs in, then calls
`POST /api/v1/licence/checkin`; the server verifies the PocketBase user token,
reads the school's `licence_active` / `licence_seats` / `licence_plan`, and
counts this computer in `licence_devices`. HTTP 200 with `active: false` is
normal for an inactive school, a removed device, or a full seat list, so the
app can show the reason. The app keeps a 14-day offline window.

Set `PB_URL` and either `PB_ADMIN_EMAIL`/`PB_ADMIN_PASSWORD` or a long-lived
`PB_ADMIN_TOKEN` to the same PocketBase the admin panel uses. With those empty,
check-in answers 503 and the legacy code path still works. The service creates
the `licence_devices` collection and the three school fields on first use, just
like the panel does.

A confirmed payment switches the school on in PocketBase automatically. If PB
is unreachable at that moment the payment is still fulfilled (never take money
without a licence), and the panel's **Schools** page can activate it by hand.

Wherever the Dart code already parses a JSON shape, this backend mirrors it
exactly so the two ends keep working together without a coordinated release.

## App updates

The app checks `/api/v1/app/update` when it starts and every six hours,
downloads a newer build in the background, checks its SHA-256 and installs it:
on Windows and Linux it closes, copies the new files over itself and reopens;
on Android it opens the system installer. Schools can turn this off in
Settings → Updates.

Publish a build from the admin panel's **App releases** page: import a tagged
GitHub release in one step (set `GITHUB_RELEASES_REPO`, plus `GITHUB_TOKEN`
for a private repository), or upload a build file. Either way the file lands
in the releases volume under the name the update check expects. Uploads are
streamed; keep any reverse proxy's body limit above `RELEASE_MAX_BYTES`
(600 MB by default).

The panel's **Play Store** page also goes through this server: it dispatches
`.github/workflows/play.yml` with the same `GITHUB_RELEASES_REPO` and
`GITHUB_TOKEN`, so the panel needs no GitHub credentials of its own. That token
must additionally have **Actions: write** on the repository. Set
`GITHUB_PLAY_WORKFLOW` / `GITHUB_PLAY_REF` only to use a different workflow or
branch.

To connect a Play Console account without creating a service-account key,
configure `GOOGLE_PLAY_OAUTH_CLIENT_ID`, `GOOGLE_PLAY_OAUTH_CLIENT_SECRET`,
`GOOGLE_PLAY_OAUTH_REDIRECT_URI`, `GOOGLE_PLAY_OAUTH_RETURN_URL`, and a random
`GOOGLE_PLAY_OAUTH_STATE_SECRET` (at least 32 bytes). Register the exact
redirect URI in the Google Cloud OAuth web client. The callback is
`https://<API-host>/api/v1/admin/play/oauth/callback`; the return URL is the
admin panel's `/play` page. The Google account must have release access to this
app in Play Console, and the Android Publisher API must be enabled in the
associated Google Cloud project. The GitHub token also needs **Secrets: read**
to display credential status and **Secrets: write** to save the refresh token
and signing credentials. The refresh token is exchanged server-side and stored
only as the encrypted `GOOGLE_PLAY_OAUTH_JSON` Actions secret. The Play workflow
uses it to refresh short-lived API tokens; the signing keystore remains a
separate Actions secret. A pre-existing
`GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` secret remains supported.

### Google Drive system backups

The admin panel's **Backups → Google Drive system backup** connects the
operator's Google account with the `drive.file` scope. Configure a Google Cloud
OAuth web client, enable the Google Drive API, and set
`GOOGLE_DRIVE_OAUTH_CLIENT_ID`, `GOOGLE_DRIVE_OAUTH_CLIENT_SECRET`,
`GOOGLE_DRIVE_OAUTH_REDIRECT_URI`,
`GOOGLE_DRIVE_OAUTH_RETURN_URL`, and a random
`GOOGLE_DRIVE_OAUTH_STATE_SECRET` (at least 32 bytes). Register the exact
callback URL `https://<API-host>/api/v1/admin/google-drive/oauth/callback`.
`GOOGLE_DRIVE_BACKUP_ENCRYPTION_KEY` must be a Fernet URL-safe 32-byte key;
generate one with:

```bash
python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
```

Keep that key in the deployment secret store and a separate secure recovery
location. It is not stored in the database or Drive; losing it makes encrypted
backups unrecoverable. OAuth refresh tokens are encrypted with the same key
before they are persisted in MySQL.

Each Drive restore point includes a consistent Python backend MySQL snapshot,
`/data` (including content, fleet snapshots and licence registry), and the
`/releases` volume. PocketBase access is not required. The archive is encrypted
with AES-256-GCM before upload. Daily automatic backups run at 02:00 UTC when
enabled in the admin panel, and the selected retention period prunes old system
archives. Full restore replaces MySQL rows and backend files; the panel
requires the exact archive filename and saves a pre-restore safety copy first.
Older version-1 archives remain readable, but their PocketBase data is not
restored. Pause school writes before restoring. This is a whole-system
operation, not a single-school restore.

By hand, copy a build into the releases volume with this exact name:

| Platform | File |
| --- | --- |
| Windows | `rssms-<version>-windows.zip` (the CI `kontaa-windows-x64.zip`) |
| Linux | `rssms-<version>-linux.tar.gz` (the CI `kontaa-linux-x64.tar.gz`) |
| Android | `rssms-<version>-android.apk` (the CI `kontaa-android.apk`) |

`<version>` is the release, e.g. `1.5.0`. Only a version higher than the
installed one is offered.

## IT rollout CLI

The admin panel's **IT rollout** page hands a school's IT person one line to
paste into a terminal. It works in cmd.exe, PowerShell and Windows Terminal on
Windows 7 and later (PowerShell 2.0 is enough), and in any Linux shell:

```text
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=3072;iex ((New-Object Net.WebClient).DownloadString('https://api.kontaa.kaascan.com/k/<code>.ps1'))"
curl -fsSL https://api.kontaa.kaascan.com/k/<code> | bash          # add sudo for every user
```

On each computer the script, after showing the green KONTAA banner:

1. finds the installed app (a running copy, shortcuts or launchers, the usual
   folders) and every local database (`%APPDATA%\com.kontaa.app\Kontaa`,
   `~/.local/share/com.kontaa.app`), for every user when run as administrator;
2. closes Kontaa after a 10-second warning, so nothing is written mid-copy;
3. backs the data up on the computer (`%ProgramData%\Kontaa\backups` or
   `%LOCALAPPDATA%\Kontaa\backups`, `/var/backups/kontaa` or
   `~/.local/share/kontaa-backups`; the last five are kept). If this fails,
   nothing else happens;
4. uploads each database, gzip'd. The server checks it, stores it under
   `FLEET_DIR/snapshots` as a server-side backup, and replays every row still
   in its `sync_queue` (rows the cloud never accepted) through the sync engine
   as the school's administrator. Replay is idempotent, so the app pushing the
   same outbox later duplicates nothing. A command scoped to a school only
   replays that school's databases;
5. downloads the newest published build (see **App updates**), checks its
   SHA-256, and swaps the app folder, keeping `<folder>.previous` and rolling
   back on failure;
6. ensures a desktop shortcut and a quick-launch entry exist (Windows desktop
   and Start menu; Linux desktop and applications menu), including when Kontaa
   was already installed and needed no update;
7. reopens Kontaa if it was open. `--no-launch` only skips reopening the app;
   shortcuts are still ensured.

Every step is posted to the server and shown live in the panel. Commands
expire (or never, if chosen) and can be switched off. Routes live in
`app/api/fleet.py`; the scripts are `app/fleet/scripts/kontaa.{sh,ps1}`.
Storage is a SQLite file in `FLEET_DIR` (`/data/fleet` in Docker), so the
rollout keeps reporting even while MySQL is being repaired. The pasted commands
use `PUBLIC_BASE_URL` (or the address the panel reached the server on).

## App content (dashboard illustration and announcements)

The admin panel's **App content** page publishes two things the app shows:

- **Dashboard illustration.** A PNG, JPEG, WebP, GIF or SVG (up to
  `CONTENT_IMAGE_MAX_BYTES`, 8 MB by default) shown beside the greeting on the
  dashboard. SVGs with scripts, `javascript:` links or `foreignObject` are
  refused. It is served at `/api/v1/app/illustration?v=<sha>`, so apps cache it
  until it changes. Hidden or removed, apps fall back to the built-in drawing.
- **Announcements.** The bar at the top of every screen: a kind (information,
  update, warning, good news), text in up to 12 languages (each computer shows
  the closest match to its own language, then the default), an optional link,
  one school or all, an optional start and end, and whether it can be closed.

Apps read `GET /api/v1/app/content?school=<code>` at start and every
minute. Feedback prompts are checked separately at
`GET /api/v1/app/feedback?school=<code>` every 8 seconds, so a new prompt
appears promptly without polling illustrations and announcements that often.
The feedback screen can target an individual active account; the app sends a
foreground presence heartbeat every 20 seconds, and the admin panel marks that
person active for 45 seconds after the last heartbeat.
Admin routes are under `/api/v1/admin/content` (`app/api/app_content.py`).
Storage is a SQLite file and the image in `CONTENT_DIR` (`/data/content` in
Docker).

## Licence payments (InTouchPay)

Schools buy or renew their licence in the app with MTN MoMo or Airtel Money.
The default price is 60,000 RWF a month (`PLAN_MONTHLY_PRICE_RWF`); coupons
created in the admin panel's **Payments** page take a percentage off.

1. The app calls `POST /api/v1/payments/checkout`. The server prices the order,
   stores a pending payment and sends InTouchPay's `requestpayment` (a form POST
   with `password = sha256(username + accountno + partnerpassword + timestamp)`).
   The payer gets a USSD prompt.
2. InTouchPay posts the result to
   `PUBLIC_BASE_URL/api/v1/payments/intouch/callback/<secret>`. The secret is
   random per payment and stored hashed; a callback is only trusted when it
   names a payment this server created and carries that payment's secret.
   Code `01` means paid.
3. A paid payment issues a new licence (or extends the current one for a
   renewal) and switches the school on in PocketBase. The app polls
   `POST /api/v1/payments/<id>/status`, then checks in again; there is no code
   to type. A 1.7+ app gets a receipt email instead of activation codes; older
   apps still receive codes. If PocketBase is down, the payment is still
   fulfilled and the panel can activate the school by hand.

Going live:

- Set `PAYMENTS_MODE=live`, `INTOUCH_USERNAME`, `INTOUCH_ACCOUNT_NO`,
  `INTOUCH_PARTNER_PASSWORD` and `PUBLIC_BASE_URL` (https, reachable from
  InTouchPay). Ask InTouch to allow-list the server's IP if they require it.
- If InTouchPay is set up to send basic auth on callbacks, set
  `INTOUCH_CALLBACK_USERNAME` / `INTOUCH_CALLBACK_PASSWORD`.
- `PAYMENTS_MODE=mock` (the default) sends nothing to InTouchPay and lets the
  app's test button approve payments, for development only.
- If money arrived but a callback never did, use **Mark paid** on the admin
  panel's Payments page with the statement reference.
- Set `PB_URL` and `PB_ADMIN_EMAIL`/`PB_ADMIN_PASSWORD` (or `PB_ADMIN_TOKEN`)
  so a confirmed payment turns the school on without an administrator.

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
configured. MySQL data lives in the `mysql-data` volume. Published app builds for
`/api/v1/app/*` live in the `releases-data` volume at `/releases`; it is a named
volume rather than a `./releases` bind mount because platform runners reject
relative host paths. Copy builds into it from the host (for example
`docker cp my-app.apk <api-container>:/releases/`); they survive redeploys.

Two settings trip people up:

- The variable is `ENVIRONMENT`, not `APP_ENV` — pydantic-settings maps field
  names, so `APP_ENV` is ignored.
- `LICENCE_SIGNING_KEY_PEM` must be the Ed25519 private key whose public half is
  bundled in the app (`assets/keys/public.pem`). Paste it as one line with `\n`
  between the PEM lines; the server normalises that form.

The admin panel reaches this API with `LICENCE_SERVER_URL` (public URL of this
stack) and `LICENCE_ADMIN_TOKEN` (same value as the API's).

### Managed platforms (OpenShip)

A platform that builds from git does not read your local `.env`. It inspects
`docker-compose.yml` and refuses to start until every `${VAR:?}` reference
exists in the project's environment settings. The five it will ask for:

| Variable | Value |
| --- | --- |
| `MYSQL_PASSWORD` | any random string; also used by the `db` service |
| `AUTH_SECRET` | any long random string |
| `LICENCE_CODE_PEPPER` | any long random string |
| `LICENCE_ADMIN_TOKEN` | must match the admin panel's `LICENCE_ADMIN_TOKEN` |
| `LICENCE_SIGNING_KEY_PEM` | Ed25519 private key, one line with `\n` |

Generate four random values plus the key line in one go:

```bash
cd backend && {
  echo "MYSQL_PASSWORD=$(openssl rand -hex 24)"
  echo "AUTH_SECRET=$(openssl rand -hex 32)"
  echo "LICENCE_CODE_PEPPER=$(openssl rand -hex 32)"
  echo "LICENCE_ADMIN_TOKEN=$(openssl rand -hex 32)"
  python3 -c 'from pathlib import Path; p=Path("../tools/rssms-license/keys/private.pem").read_text().strip(); print("LICENCE_SIGNING_KEY_PEM=" + p.replace("\n", "\\n"))'
}
```

Paste the five lines into the platform's environment editor and redeploy. In the
dashboard that is the import screen's **Environment Variables** step or
**Project → Settings → Environment**; from the CLI, with the project ID:

```bash
openship project env set <projectId> \
  MYSQL_PASSWORD=... AUTH_SECRET=... LICENCE_CODE_PEPPER=... \
  LICENCE_ADMIN_TOKEN=... LICENCE_SIGNING_KEY_PEM=... --secret
```

Set them at **project scope** (or on the `api` service). A value entered only on
the `db` service is invisible to `api`, which requires all five, and the
deployment fails with the same "not configured" list. Values are stored in the
platform's database, not in git.

## Production

The production and staging environments are backed by MySQL. Licensing tables
are created on startup from `app/db.py`; the sync backend remains in-memory and
is intended for development and demos only. In production, replace
`app/services/sync_backend.py` with a MySQL-backed implementation.
