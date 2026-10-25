# Licensing

RSSMS uses signed licence keys to decide whether the app may write.

Reads never require a licence. A school can always open the app and look at its
own stock records; only creating and changing records needs an activated key.

## The short version

| You want | Type this |
| --- | --- |
| A one-minute demo key | `rssms-license generate --school-id GH-9558 --duration 1m` |
| A year for a real school | `rssms-license generate --school-id GH-9558 --duration 1y --out gh-9558.key` |
| A key that never expires | `rssms-license generate --school-id GH-9558 --duration lifetime` |
| Check a key before sending it | `rssms-license verify --key "$(cat gh-9558.key)"` |

Then paste the key into the app under **Settings → Licence**.

## Two activation modes

| Mode | What the school receives | When to use |
| --- | --- | --- |
| **Server-managed** (default for new installations) | A six-digit, single-use code per seat | The normal deployment. The server enforces seats and can revoke a device at its next check-in. |
| **Offline Ed25519 key** (legacy) | One long signed key | Existing customers, demos, and schools with no reliable connection to the licence server. |

### Server-managed licensing

The admin panel asks the licensing authority for `N` codes when a licence is
issued. Each code is shown **once**; the server stores only an HMAC-SHA256
hash. The school types one code into the app, the server claims a seat, binds
it to the machine fingerprint, and returns a short-lived Ed25519 token. The
token is verified offline with the same public key the app already bundles.

The app checks in every six hours (server policy). It may keep working for a
48-hour grace window without a successful check-in. A revoked device, a
suspended licence, or a hardware change that has not been approved stops
writes at the next check-in. Time is anchored to the licence's `valid_from`:
the server's clock is authoritative, and a local clock wound backwards is
treated as tampering.

The licensing API lives on the Python service:

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/api/v1/licence/activate` | Claim a seat with a six-digit code. |
| `POST` | `/api/v1/licence/heartbeat` | Rotate the token and refresh policy. |
| `POST` | `/api/v1/admin/licences` | Issue a licence and return its codes. |
| `POST` | `/api/v1/admin/licences/{id}/revoke` | Revoke the whole licence. |
| `POST` | `/api/v1/admin/licences/{id}/devices/{device}/revoke` | Free one seat. |
| `POST` | `/api/v1/admin/licences/{id}/codes/{code}/reissue` | Replace a lost code. |

Admin calls require `X-Admin-Token: $LICENCE_ADMIN_TOKEN`. Production builds
of the app must set `RSSMS_LICENCE_API_BASE_URL` to this service; PocketBase
continues to serve auth and sync. The email-verification endpoints
(`/api/v1/auth/request-verification`, `/api/v1/auth/verify-email`) live on the
same Python service and use the same build setting.

## How an offline key works

A key is one long line you can copy and paste:

```
eyJ2IjoxLCJzY2hvb2xfbmFtZSI6IkVjb2xlIFByaW1haXJlIGRlIEtpZ2FsaSIs…
```

That line is Base64 of a small JSON document carrying the school, the plan,
the dates and a digital signature:

```json
{
  "v": 1,
  "licence_id": "0bf5eb52-b3c5-45e3-a1c2-a6ced039791d",
  "school_id": "GH-9558",
  "school_name": "École Primaire de Kigali",
  "plan": "premium",
  "seats": 12,
  "issued_at": "2026-10-18T22:03:45Z",
  "expires_at": "2027-10-18T22:03:45Z",
  "duration_label": "1 year",
  "machine_id": null,
  "issued_to": "school admin",
  "notes": "",
  "signature": "23qj43t0MVzg8R2Uk3elD9uELNDz20N8ag4BeVEGLCtONI…"
}
```

The signature is **Ed25519**, computed over every field except the signature
itself. It is what makes the key trustworthy: changing any value — even
raising `seats` — invalidates it immediately.

## Offline keys by design

This section describes the legacy Ed25519 key path. It is still supported and
is what `rssms-license` mints. Verification needs no server, no network and no
phone-home. The app bundles
only the **public** key (`assets/keys/public.pem`), which can check a
signature but can never produce one. A school in a building with no internet
gets exactly the same experience as one with fibre.

For an offline key there is no activation server to keep running and no way
for a network outage to lock a school out of its own records. A server-managed
licence uses the same signature check, but adds seat enforcement and a
heartbeat; its offline grace window is described above.

## The two keys

| File | Ships in the app? | Purpose |
| --- | --- | --- |
| `tools/rssms-license/keys/private.pem` | **Never** | Signs new keys. Whoever holds it can issue licences. |
| `assets/keys/public.pem` | Yes | Verifies keys. Useless for issuing. |

The private key is listed in `.gitignore` and must stay that way. If it is
ever committed, treat it as compromised: generate a new keypair, ship an app
update carrying the new public key, and reissue every licence.

To rotate:

```bash
ssh-keygen -t ed25519 -f tools/rssms-license/keys/private.pem -N '' -m PKCS8
cp tools/rssms-license/keys/private.pem.pub assets/keys/public.pem
```

## Durations

| Flag | Meaning |
| --- | --- |
| `--duration 90s` | 90 seconds |
| `--duration 5m` | 5 minutes |
| `--duration 1h` | 1 hour |
| `--duration 12h` | 12 hours |
| `--duration 30d` | 30 days |
| `--duration 2w` | 2 weeks |
| `--duration 1y` | 365 days |
| `--duration lifetime` | Never expires |
| `--expires 2027-01-01` | Until the end of that day, UTC |

The shortest key is one minute — long enough to prove a key works, short
enough to be safe if it is pasted somewhere public.

## What the school sees

The app warns well before a key runs out:

| Time left | Banner |
| --- | --- |
| More than 3 days | Nothing |
| Under 3 days | Yellow — "Renew soon" |
| Under 1 hour | Red — "Expiring shortly" |
| Past expiry | Red — "Read-only", plus a 14-day grace period |
| Lifetime | Nothing |

A key past its expiry date does **not** delete anything. The app drops to
read-only so records stay intact and visible while the renewal is arranged,
and keeps write access for 14 days of grace to cover a weekend or a holiday.

## Plans

| Plan | Features |
| --- | --- |
| `basic` | core |
| `standard` | core, reports, sync |
| `premium` | core, reports, sync, multi_store, audit |

## Older keys

Keys shaped like `payload.signature` (two dot-separated parts) were issued by
an earlier tool and are still accepted. They use a shared-secret HMAC rather
than Ed25519 and are confirmed against a server when one is reachable. Both
formats continue to work; new keys should use `rssms-license`.

## Troubleshooting

| Message | What it means |
| --- | --- |
| `does not look like a licence key` | Something was lost when copying. Paste the whole line. |
| `signature does not check out` | The key was altered, or it was made with a different keypair. |
| `issued to a different school` | The key's `school_id` does not match this installation. |
| `issued for a different computer` | The key is bound to another machine. |
