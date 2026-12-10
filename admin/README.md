# Kontaa admin panel

The operations side of Kontaa: issue and revoke licence keys, disable or delete
school accounts, see which devices are syncing, and back the whole instance or a
single school up. It talks to the same PocketBase the Flutter desktop and Android
apps sync against, and it is the only place an operator can hold a licence signing
key without holding the repository.

Next.js 16 App Router, styled with the app's own theme — `lib/core/theme/app_colors.dart`
is the source of truth and `src/app/globals.css` mirrors it, including the Gilroy
faces in `public/fonts`.

## Prerequisites

- Node 24 (the CI job and the Dockerfile both use 24).
- A PocketBase **superuser** account. The panel signs in as that one account; its
  email is configured server-side, so there is no user list to enumerate and nothing
  to phish.
- The Ed25519 licence key pair, to issue keys. The private half is
  `tools/rssms-license/keys/private.pem` (gitignored) and its public half is what
  every installed app bundles as `assets/keys/public.pem`.

## Run it locally

```bash
cd admin
cp .env.example .env.local    # fill in PB_ADMIN_EMAIL and ADMIN_SESSION_SECRET
npm install
npm run dev
```

`ADMIN_SESSION_SECRET` seals the session cookie: `openssl rand -hex 32`.

Development needs no `KONTAA_LICENCE_KEY_PEM`: the default private-key path points at
the one `tools/rssms-license` already uses, and the default public-key path at
`assets/keys/public.pem`.

| Script              | What it does                                                    |
| ------------------- | --------------------------------------------------------------- |
| `npm run dev`       | Dev server with Turbopack.                                       |
| `npm run build`     | Production build, `output: "standalone"`.                        |
| `npm run start`     | Serve the built app.                                            |
| `npm run lint`      | ESLint, including the Next React-compiler rules.                 |
| `npm run typecheck` | `tsc --noEmit`.                                                 |
| `npm run test`      | Vitest, including the golden fixture from the Python licence CLI. |

## Environment

Every value below is read per request on the server; none of it is in the client
bundle, and there are no `NEXT_PUBLIC_` names in this app. `admin/.env.example`
documents the same list.

| Variable | Required | Purpose |
| --- | --- | --- |
| `PB_URL` | no | PocketBase to talk to. Defaults to the production host. |
| `PB_ADMIN_EMAIL` | yes | The superuser the panel signs in as. |
| `ADMIN_SESSION_SECRET` | yes | 32+ bytes, hex or base64. Seals the session cookie; rotating it signs every operator out. |
| `KONTAA_LICENCE_KEY_PEM` | to issue | Private key inline. Preferred in production — nothing on disk to leak into an image. |
| `KONTAA_LICENCE_KEY_PATH` | to issue | Private key on disk. Dev default `../tools/rssms-license/keys/private.pem`. |
| `KONTAA_LICENCE_PUBLIC_KEY_PEM` / `KONTAA_LICENCE_PUBLIC_KEY_PATH` | to verify | The public half the app ships, used to answer "will this key activate?". |
| `LICENCE_SERVER_URL` | no | FastAPI licensing service. When set, issuing creates server-managed six-digit codes instead of a local key, releases are managed on it, and the Play Store page can publish. |
| `LICENCE_ADMIN_TOKEN` | with server | Shared secret sent as `X-Admin-Token` to the licensing service. |
| `ADMIN_INSECURE_COOKIES` | no | `1` drops the cookie `Secure` flag. Only for a plain-HTTP deployment on a trusted segment; see Deploying. |

The standalone server (`node server.js`) does **not** read `.env` files — that is a
`next dev` / `next start` convenience. In containers and systemd units, pass real
environment variables.

## What the panel does

**Licences** (`/licences`) — issue a licence for a school (plan, seats, term,
issued-to, notes, optional machine binding). With `LICENCE_SERVER_URL` set this
creates single-use six-digit codes on the FastAPI licensing service and lists the
server's licences, seats, codes and devices; without it the panel mints a local
offline key. Operators can revoke a licence, revoke one device to free a seat,
suspend/resume, extend, and reissue or revoke codes. Every server action is
recorded in the licensing audit trail.

**Schools** (`/schools`) — the tenant rows and their details, including the logo path
the branded need-list PDF uses. Each row also carries the panel's Remove/Restore and
Delete-permanently actions (see Records).

**Records** (`/records`) — any row of the 17 synced collections plus `user_sessions`,
one collection at a time, filterable by school and searchable by code/name/username.
Deleting here is offered in two modes, and neither is PocketBase's raw delete:

- *Remove* stamps `deleted_at` — a tombstone. The row stays, no relation is
  cleared, nothing cascades, the school's apps are told at their next pull
  exactly as if the delete had come from inside the app, and Restore is one
  click. Users also get the `status`/`is_active` flags the sync hooks honour.
- *Delete permanently* is the only hard delete. It demands the record's label
  typed in plus a written reason, and before deleting the panel runs a
  dependency scan PocketBase does not: every relation field of every collection
  is queried for live (untombstoned) rows pointing at this record. If anything
  is found, the delete is refused and the answer names the collection, the field
  and sample ids — the operator learns what to remove first instead of meeting
  the fixed "record is part of a required relation reference" sentence. A
  pointer that cannot be read counts as a blocker, never as a pass.

Collections without a `deleted_at` field offer only the permanent mode. The
migration `pb_migrations/1761780000_record_tombstones.js` adds `deleted_at` to
every synced collection (importable by dropping it in and restarting
PocketBase), so Remove works everywhere; `user_sessions` is left alone because
its equivalent is `revoked_at`.

**Accounts** (`/accounts`) — every app user, filterable by school. Disable sets
`status: suspended` and `is_active: false`, which is exactly what
`pb_hooks/sync.js:69-80` honours, so that account's next sync call is refused. Re-enable
restores `status: active`. Remove and Delete permanently are the Records actions on
this screen too — the last `active` admin of a school cannot be disabled, removed or
purged, and `_superusers` is never touched from either screen.

**Devices** (`/devices`) — `sync_devices`: install id, machine id, label, app version,
last seen, last pull, and the same Remove/Delete actions for retiring stale rows.

**Virtual office** (`/office`) — a live view of registered school users and the
computers they use. Presence is based on a signed-in session or a device sync
within the last 30 minutes; user account access is shown separately. Live
feedback questions and answer counts appear alongside the school offices, with
a link to push another question. The view refreshes every minute.

**Play Store** (`/play`) — edit the Android store listing (title, short and full
description, release notes, track and release status) and publish it. The panel
holds neither the Google OAuth client secret, Play refresh token, upload keystore
nor a GitHub token:
it asks the licensing server to dispatch `.github/workflows/play.yml` with the
`GITHUB_RELEASES_REPO` and `GITHUB_TOKEN` that server already has (the token
needs **Actions: write**). That workflow builds the signed AAB, renders the app's
screens as 1080×1920 phone screenshots, writes the listing into
`fastlane/metadata/android/en-US/` and uploads through the Play Developer API
(or Fastlane for an existing service-account setup). The page also lists recent
runs. Pushing a `v*` tag runs the same
workflow with the checked-in listing and the internal/draft defaults.

The **Connect Google Play** button opens Google's consent page; sign in with a
Google account that has release access to this app in Play Console. The
licensing server stores the returned OAuth refresh token, encrypted as the
`GOOGLE_PLAY_OAUTH_JSON` GitHub Actions secret. Configure the OAuth web client,
callback and return URLs on the licensing server as documented in
`backend/deploy.env.example`; the OAuth callback URL must also be registered in
Google Cloud. The GitHub token needs **Secrets: read** to show credential status,
**Secrets: write** to save credentials and **Actions: write** to publish. The
Android upload keystore, passwords and alias still need to be
entered once on this page and are stored as `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`.
Secrets are write-only by design; keep your own backup of the keystore.
Existing `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` setups continue to work.

**Backups** (`/backups`) — three kinds:

- *Google Drive system backup*: encrypted full restore points containing the
  PocketBase archive, a consistent MySQL snapshot, backend data volume and
  published releases. Google OAuth uses the `drive.file` scope, tokens are
  encrypted in MySQL, and the archive is AES-256-GCM encrypted before upload.
  The page supports daily 02:00 UTC backups, retention, typed full-system
  restore confirmation and a pre-restore safety copy.
- *Whole instance* through PocketBase's own backup API: create, list with sizes,
  download via the panel (the files token never reaches the browser), restore, delete.
  Restore replaces the entire instance, so it sits behind a typed confirmation.
- *Per school*: a portable JSON walk over the synced collections in foreign-key-safe
  order with a `school` filter — PocketBase exposes no export endpoint — which is also
  what makes "restore one school" possible later.

Below them, the panel's own recent actions are listed, so an operator can see who did
what.

Drive setup is backend-side: enable Google Drive API in Google Cloud, create a
Web OAuth client, register
`https://<backend-host>/api/v1/admin/google-drive/oauth/callback`, then set the
`GOOGLE_DRIVE_OAUTH_*` variables and a generated
`GOOGLE_DRIVE_BACKUP_ENCRYPTION_KEY` in the backend deployment environment
(see `backend/deploy.env.example`). Set the same `PB_URL` and superuser
credentials/token used by the panel so automatic backups can include and
restore PocketBase as well as MySQL. Keep the encryption key backed up
separately: encrypted Drive archives cannot be restored without it. Restore
replaces all system data and should only be run while schools are not writing.

**Danger zone** (`/danger`) — one action that empties both stores before go-live, so
a new deployment does not inherit test schools. It deletes every row in the 17 synced
collections (including departments, department approvers and requisition approvals),
`user_sessions`, `kontaa_licences` and the audit trail on PocketBase, and calls
`POST /api/v1/admin/system/truncate` on the licensing server to clear licences, codes,
devices, sessions, payments, coupons and its audit tables. Children are deleted before
parents, and a final read proves every collection is empty. Superusers, backups, app
releases and `plans` are kept. It needs `DELETE ALL DATA` typed in and a written
reason, keeps no undo, and records itself as the first row of the fresh audit trail.

Every mutation is a POST, requires the CSRF header, requires the target named exactly
in a confirmation box, and is written to `kontaa_admin_actions` with actor, action, target,
school and note.

## Security model

- The superuser token never reaches the browser. It is AES-256-GCM sealed into an
  `httpOnly`, `sameSite=lax` cookie and decrypted only on the server.
- Mutating requests must carry `x-kontaa-csrf` matching a value derived from that
  cookie and mirrored in a readable one (double submit). A cross-site form can send
  the cookie but cannot read it, so it cannot produce the header.
- Every API response is `Cache-Control: no-store`: a licence key and an account row
  are both things a shared cache should never keep.
- Login is throttled in memory — five failures in fifteen minutes locks the address
  out for fifteen. That is a single-instance assumption; behind more than one
  container, do the throttling in the proxy.
- `proxy.ts` bounces unauthenticated requests to `/login` with a `next` return path,
  and keeps `no-store` / `noindex` on panel routes.
- Responses set `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`,
  `X-Content-Type-Options: nosniff`, a `Permissions-Policy`, and a CSP of
  `frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'`.
  There is deliberately no `script-src`: this Next version injects no nonce, so a
  `script-src 'self'` would break the bootstrap scripts without protecting anything.
- Sessions last eight hours. An expired or invalidated token sends the operator back
  to the sign-in screen with an explanation instead of a 500.

## Licence keys

A key is one long base64url line. The payload is `v, licence_id, school_id,
school_name, plan, seats, issued_at, expires_at, duration_label, machine_id, issued_to,
notes`; the signature is Ed25519 over the canonical JSON — keys sorted, `,`/`:`
separators, raw UTF-8, `signature` excluded from the signed bytes — and both the
signature and the token are base64url **without padding**. Timestamps are
`YYYY-MM-DDTHH:MM:SSZ`, a lifetime key carries `expires_at: null`, plans are `basic`,
`standard`, `premium`, and `v` is 1.

`src/lib/licence/signer.test.ts` pins that contract to the reference implementation
with a golden fixture produced by `tools/rssms-license` (`tool/make_licence_fixture.py`
regenerates it — never hand-edit `signer.fixture.json`, those bytes are the contract).
The fixture is signed by the real private key and verified against
`assets/keys/public.pem`, so a green test run means a key minted here activates in the
app a school already installed.

Rotating the pair means shipping a new `assets/keys/public.pem` in an app release; keys
signed with the old key stop verifying in apps that carry the new one.

## The two collections the panel owns

`kontaa_licences` (the registry of keys this panel minted) and `kontaa_admin_actions`
(the audit trail). On first use the panel creates them with the superuser token and
**no list/view/create/update/delete rules at all**, which leaves them reachable by
superusers only — no app client can ever read them.

They are prefixed rather than called `licences` and `admin_actions` because the live
host already carries a collection named `licences`, its list rule is open to anonymous
visitors, and its fields are not the ones this panel writes. Minted keys must not go
somewhere a stranger can list them, so the panel uses names nobody else has. That host
collection is untouched by the panel and should be closed or deleted by whoever made it
— see "Before this panel sees real data".

An existing name is no longer taken on trust: before writing, the panel reads the
collection it is about to use and, if a field it writes is missing, adds it (the server's
own field list is echoed back, so nothing existing is dropped) and nulls any rule that is
not already superuser-only.

If the host forbids creating collections over HTTP, the panel names the collection in
its error. Create it in the PocketBase dashboard instead, with exactly these fields:

- `kontaa_licences`: `licence_id` (unique), `school_id`, `school_name`, `plan`, `seats`
  (number, integer only), `issued_at` (date), `expires_at` (date), `duration_label`,
  `machine_id`, `issued_to`, `notes`, `key`, `status`, `revoked_reason`, `created_by`
- `kontaa_admin_actions`: `actor`, `action`, `target`, `school`, `note`

Leave every access rule blank on both — a blank rule means superusers only, while an
expression such as `@request.auth.id != ""` would publish every licence key to anyone
with the URL. Set `status` to `active` on issue, `revoked` on revoke.

Reading them is deliberately forgiving. The panel asks for `sort=-created` and, if the
server refuses, pays one more request for an unordered page and orders it here — a
refused sort took the whole registry screen down once, and PocketBase reports it as the
fixed sentence "Something went wrong while processing your request." with no field
named. If a read still fails, that message says which collection to delete in the
dashboard and reload; the panel recreates its own from the field lists above.

## Deploying

```bash
# from the repository root — the context is the root because the image bakes the
# app's licence public key in
docker build -f admin/Dockerfile -t kontaa-admin .
docker run -d --name kontaa-admin -p 127.0.0.1:3000:3000 \
  -e PB_ADMIN_EMAIL=ops@example.com \
  -e ADMIN_SESSION_SECRET="$(cat /run/secrets/admin_session_secret)" \
  -e KONTAA_LICENCE_KEY_PEM="$(cat /run/secrets/licence_key_pem)" \
  kontaa-admin
```

The image builds on `node:24-slim`, runs as a non-root user, listens on 3000 and
health-checks `/login`. The repository-root `.dockerignore` stops the build context from
picking up the Flutter app's `build/` directory (1.8 GB on this machine) or the signing
keystore; it is a root file rather than a BuildKit-style `admin/Dockerfile.dockerignore`
so the image also builds on a Docker without buildx, where only the root file is read.
Put the panel behind TLS at a proxy; the container itself is plain HTTP.

**Serving it over plain HTTP will not log in.** In a production build the session
cookie carries `Secure`, so the browser discards it and the operator loops back to the
sign-in screen. `ADMIN_INSECURE_COOKIES=1` drops the flag for a panel confined to a
network segment where nobody between the browser and the container can read the
traffic — that is the entire reason the opt-out exists, and it is the whole risk.

Two PocketBase host settings affect backups: the backup directory and
`maxKeepBackupFiles` (older archives are pruned once the limit is reached), both under
backup settings in `pb_data/pocketbase.yml` or the dashboard. The panel can only list
and download what the host keeps.

## Before this panel sees real data

Verified against the production host while building this panel, and still true:

1. **All 17 synced collections answer an unauthenticated `GET
   /api/collections/{name}/records` with `200`.** Their `listRule`/`viewRule` are open
   to guests. Sync itself is scoped (`pb_hooks/sync.js` refuses an account with no
   school and filters every pull by it), but the REST API is not, so anyone can read
   every school's rows directly. Scope the rules to mirror what sync already enforces —
   for the tenant collections:

   ```
   @request.auth.id != "" && @request.auth.school = school
   ```

   and for `roles`, which also holds shared system rows:

   ```
   @request.auth.id != "" && (@request.auth.school = school || school = "")
   ```

   Confirm in the dashboard that `users.school` holds the same kind of value as a
   record's `school` field — sync assumes it does at `sync.js:76` and `sync.js:229` —
   and match `schools` on that same value (`= id` for a relation, `= code` for text).
   An empty rule means superuser-only, which is the right setting for anything the app
   does not read over REST.

   The host has a 15th collection in the same state: `licences` answers `200` to an
   unauthenticated list call and held 0 rows when this was checked. The panel does not
   use it — it writes to `kontaa_licences`, which it creates itself — so close that
   collection's rules or delete it. Leaving a guest-readable collection named for
   licences invites the next person to put real keys in it.

2. **`schools` has 0 rows.** `POST /api/rssms/school-signup` on the host is not
   populating it, so there is nothing for the panel to list or export. That route is
   registered host-side and is not in this repository's `pb_hooks/` — it needs looking
   at there.

3. `PB_ADMIN_EMAIL` must name a real `_superusers` account. Nothing in this directory
   stores a password.

## Unrelated, but easy to confuse

`backend/` is a legacy FastAPI service with its own **HMAC** licence format
(`<base64 payload>.<base64 hmac>`, camelCase fields, registry file
`backend/data/licences.json`). This panel does not use it and does not issue that
format. The app accepts the Ed25519 keys issued here; the legacy HMAC path in the app
stays disabled unless a build is given `RSSMS_LICENCE_SECRET`.
