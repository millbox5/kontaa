# Kontaa admin panel

The Kontaa control panel is moving its operator identity and data to the Python
backend and MySQL. Admin sign-in now uses a MySQL-backed owner/team account,
email verification codes, and per-operator permissions. The Overview and Team
Access, Accounts, Licences, App Content/Feedback, Releases, IT/Android Rollout,
Play Store, Payments, Plans, Backups, SMTP Settings, School Profiles, Devices,
and Virtual Office screens use this path.
Remaining PocketBase-dependent screens are disabled until their data paths are
migrated.

Next.js 16 App Router, styled with the app's own theme — `lib/core/theme/app_colors.dart`
is the source of truth and `src/app/globals.css` mirrors it, including the Gilroy
faces in `public/fonts`.

## Prerequisites

- Node 24 (the CI job and the Dockerfile both use 24).
- A running Python backend with MySQL and SMTP configured. The backend creates
  the initial owner account without a password; the owner sets one after
  verifying access to the configured email address.
- The Ed25519 licence key pair, to issue keys. The private half is
  `tools/rssms-license/keys/private.pem` (gitignored) and its public half is what
  every installed app bundles as `assets/keys/public.pem`.

## Run it locally

```bash
cd admin
cp .env.example .env.local    # set LICENCE_SERVER_URL and ADMIN_SESSION_SECRET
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
| `LICENCE_SERVER_URL` | yes | Python backend URL; Admin auth and migrated data are served here. |
| `ADMIN_SESSION_SECRET` | yes | 32+ bytes, hex or base64. Seals the session cookie; rotating it signs every operator out. |
| `KONTAA_LICENCE_KEY_PEM` | to issue | Private key inline. Preferred in production — nothing on disk to leak into an image. |
| `KONTAA_LICENCE_KEY_PATH` | to issue | Private key on disk. Dev default `../tools/rssms-license/keys/private.pem`. |
| `KONTAA_LICENCE_PUBLIC_KEY_PEM` / `KONTAA_LICENCE_PUBLIC_KEY_PATH` | to verify | The public half the app ships, used to answer "will this key activate?". |
| `ADMIN_INSECURE_COOKIES` | no | `1` drops the cookie `Secure` flag. Only for a plain-HTTP deployment on a trusted segment; see Deploying. |

On the Python backend, set `ADMIN_OWNER_EMAIL` to
`tuyishimireemmanuel24@gmail.com` and `ADMIN_PANEL_URL` to the panel origin.
Set a working SMTP relay: owner setup, sign-in 2FA, and team invitations fail
closed when verification mail cannot be delivered in production.

The standalone server (`node server.js`) does **not** read `.env` files — that is a
`next dev` / `next start` convenience. In containers and systemd units, pass real
environment variables.

## What the panel does

> Migration note: Admin login and migrated operational data use the
> Python/MySQL backend. Destructive data tools remain unavailable.

**Licences** (`/licences`) — manage server-issued licences, seats, activation
codes, and devices through the Python backend. Operators can issue, revoke,
suspend/resume, extend licences, and reissue or revoke codes. Actions are
recorded in the licensing audit trail.

**School profiles** (`/schools`) — read-only profiles synchronized to the
Python/MySQL backend. Use Accounts to manage school and user access and Licences
to manage seats. Operators with backup/export permission can download a
per-school JSON export from this page; it is generated from MySQL and excludes
authentication secrets and user signatures.

**Records** (`/records`) — read-only, paginated view of synced MySQL records,
filterable by collection, school, search term, and removal status. Changes are
made in the app; the Admin panel does not mutate synced records.

**Accounts & access** (`/accounts`) — view schools and app accounts from the
Python backend, search/filter accounts, pause a school, or deactivate an
individual account. Access changes are server-enforced; they do not delete
records, and access can be restored.

**Devices** (`/devices`) — backend-registered installations, including install
and machine ids, school, app version, last seen, and last pull.

**Issues** (`/issues`) — computer sign-in refusals recorded by the backend,
filterable by open, resolved, or dismissed status. Operators can resolve,
dismiss, or reopen a report.

**Virtual office** (`/office`) — recent user sessions and registered devices
from MySQL, with current presence calculated from session check-ins. Live
feedback questions and answer counts appear alongside the session view, with a
per-school character desk view and a link to push another question.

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

**Backups** (`/backups`) — encrypted Python/MySQL backup archives stored in
Google Drive. OAuth tokens are encrypted in MySQL and archives are encrypted
before upload. The page supports scheduled backups, retention, restore
confirmation, and pre-restore safety copies. Per-school exports are provided
separately from School profiles.

**Unavailable legacy screens** — Danger Zone remains hidden/blocked; do not
configure PocketBase for the Admin login or migrated screens.

Every mutation is a POST, requires the CSRF header, requires the target named exactly
in a confirmation box, and is written to `kontaa_admin_actions` with actor, action, target,
school and note.

## Security model

- The Python backend's Admin session token never reaches the browser. It is
  AES-256-GCM sealed into an `httpOnly`, `sameSite=lax` cookie and decrypted
  only on the server.
- Mutating requests must carry `x-kontaa-csrf` matching a value derived from that
  cookie and mirrored in a readable one (double submit). A cross-site form can send
  the cookie but cannot read it, so it cannot produce the header.
- Every API response is `Cache-Control: no-store`: a licence key and an account row
  are both things a shared cache should never keep.
- Login and verification attempts are rate-limited in MySQL by email and client.
- `proxy.ts` bounces unauthenticated requests to `/login` with a `next` return path,
  and keeps `no-store` / `noindex` on panel routes.
- Responses set `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`,
  `X-Content-Type-Options: nosniff`, a `Permissions-Policy`, and a CSP of
  `frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'`.
  There is deliberately no `script-src`: this Next version injects no nonce, so a
  `script-src 'self'` would break the bootstrap scripts without protecting anything.
- Sessions last eight hours. An expired or invalidated token sends the operator back
  to the sign-in screen with an explanation instead of a 500.

## Legacy licence-key notes

This section describes the previous PocketBase-backed licence UI. It is not
currently exposed while the operational screens are being migrated.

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

## Legacy PocketBase implementation notes (disabled)

The notes below describe the previous PocketBase implementation only. The
current Admin login, Overview, and Team Access do not require PocketBase.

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
  -e LICENCE_SERVER_URL=https://api.kontaa.kaascan.com \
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

The backup UI and its PocketBase configuration are disabled during the migration.

## Current backend configuration

Set `ADMIN_OWNER_EMAIL` and `ADMIN_PANEL_URL` on the Python backend, along with
MySQL and SMTP settings. The owner account starts without a password and is
activated through the emailed setup code.

## Unrelated, but easy to confuse

The Python backend handles Admin authentication, email verification, and
team permissions. Licence signing remains Ed25519-based and is separate from
the Admin identity store.
