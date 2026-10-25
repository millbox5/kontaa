/**
 * The Kontaa licence signer.
 *
 * A licence key is one pasteable string: base64url of a JSON payload that
 * carries its own Ed25519 signature. The app verifies it offline against the
 * public key it bundles (`assets/keys/public.pem`), so nothing here needs a
 * server, and the private key never leaves this machine.
 *
 * ## Byte-for-byte compatibility
 *
 * `tools/rssms-license/rssms_license.py` is the reference implementation and the
 * panel must produce identical bytes, because a licence is only as good as the
 * verifier's agreement on what was signed. Three rules carry that:
 *
 *  1. the signed bytes are the payload **without** its `signature` field, keys
 *     sorted, `,`/`:` separators and no whitespace (rssms_license.py:160-180);
 *  2. non-ASCII is left raw, never `\u`-escaped, so "École" verifies — that is
 *     the CLI's `ensure_ascii=False`;
 *  3. signature and token are base64url **without padding**.
 *
 * Dart reaches the same bytes from a map built in sorted order
 * (`lib/services/licence/offline_licence.dart:151`). `signer.test.ts` pins all
 * three implementations to a fixed payload.
 */

import {
  createPrivateKey,
  createPublicKey,
  sign as ed25519Sign,
  verify as ed25519Verify,
} from "node:crypto";

/** Key format version the app accepts. See OfflineLicenceCodec.supportedVersion. */
export const LICENCE_VERSION = 1;

export const LICENCE_PLANS = ["basic", "standard", "premium"] as const;
export type LicencePlan = (typeof LICENCE_PLANS)[number];

/** Seconds in a year, as the app counts it: 365 days. */
export const YEAR_SECONDS = 31_536_000;
export const DAY_SECONDS = 86_400;

/**
 * The signed payload. Field names are snake_case on purpose: they are the wire
 * names the CLI and the app already agreed on, not TypeScript style.
 */
export interface LicencePayload {
  v: number;
  licence_id: string;
  /** The school's code, e.g. `GH-9558` — what the app matches against. */
  school_id: string;
  school_name: string;
  plan: LicencePlan;
  seats: number;
  issued_at: string;
  /** `null` for a lifetime key. */
  expires_at: string | null;
  duration_label: string;
  machine_id: string | null;
  issued_to: string;
  notes: string;
  signature?: string;
}

export class LicenceSigningError extends Error {}

/** The fields the signature covers, already in canonical (sorted) order. */
const CANONICAL_FIELDS: (keyof Omit<LicencePayload, "signature">)[] = [
  "duration_label",
  "expires_at",
  "issued_at",
  "issued_to",
  "licence_id",
  "machine_id",
  "notes",
  "plan",
  "school_id",
  "school_name",
  "seats",
  "v",
];

/**
 * The exact bytes the signature covers: sorted keys, no spaces, raw UTF-8, and
 * never the `signature` field itself.
 */
export function canonicalBytes(payload: LicencePayload): Buffer {
  return Buffer.from(JSON.stringify(sortFields(payload)), "utf8");
}

function sortFields(payload: LicencePayload): Record<string, unknown> {
  const ordered: Record<string, unknown> = {};
  for (const field of CANONICAL_FIELDS) ordered[field] = payload[field];
  const extra = Object.keys(payload).filter(
    (key) => key !== "signature" && !(key in ordered),
  );
  if (extra.length > 0) {
    throw new LicenceSigningError(
      `This payload has a field the licence format does not define: ${extra.join(", ")}.`,
    );
  }
  return ordered;
}

/** base64url without padding, which is what both other implementations emit. */
export function encodeBase64Url(bytes: Buffer): string {
  return bytes.toString("base64url").replace(/=+$/, "");
}

function decodeBase64Url(value: string): Buffer {
  const padding = "=".repeat((4 - (value.length % 4)) % 4);
  return Buffer.from(value + padding, "base64url");
}

/** A timestamp in the format the CLI writes: second precision, UTC, no millis. */
export function formatInstant(at: Date): string {
  return at.toISOString().replace(/\.\d{3}Z$/, "Z");
}

const UNIT_NOUNS = {
  s: "second",
  m: "minute",
  h: "hour",
  d: "day",
  w: "week",
  y: "year",
} as const;

export type DurationUnit = keyof typeof UNIT_NOUNS;

function plural(word: string, amount: number): string {
  return `${trimNumber(amount)} ${word}${amount !== 1 ? "s" : ""}`;
}

/** Python's `{amount:g}`: `1`, not `1.0`. */
function trimNumber(value: number): string {
  return Number.isInteger(value) ? String(value) : String(Number(value.toFixed(6)));
}

/**
 * Human label for a term, matching the CLI's `label_for` (rssms_license.py:79):
 * when the operator asked for a unit, that unit survives in the label, so a
 * `90d` key says "90 days" and not "13 weeks".
 */
export function durationLabel(
  seconds: number | null,
  unit?: DurationUnit,
  amount?: number,
): string {
  if (seconds === null) return "lifetime";
  if (unit && amount && amount > 0) return plural(UNIT_NOUNS[unit], amount);
  if (seconds < 60) return plural("second", seconds);
  if (seconds < 3600) return plural("minute", Math.floor(seconds / 60));
  if (seconds < DAY_SECONDS) return plural("hour", Math.floor(seconds / 3600));
  if (seconds < 604_800) return plural("day", Math.floor(seconds / DAY_SECONDS));
  if (seconds < YEAR_SECONDS) return plural("week", Math.floor(seconds / 604_800));
  return plural("year", Math.floor(seconds / YEAR_SECONDS));
}

/** The terms the issue form offers. */
export interface DurationPreset {
  readonly id: string;
  readonly label: string;
  readonly seconds: number | null;
  readonly unit?: DurationUnit;
  readonly amount?: number;
}

export const DURATION_PRESETS = [
  { id: "30s", label: "30 seconds", seconds: 30, unit: "s", amount: 30 },
  { id: "5m", label: "5 minutes", seconds: 5 * 60, unit: "m", amount: 5 },
  { id: "30m", label: "30 minutes", seconds: 30 * 60, unit: "m", amount: 30 },
  { id: "1h", label: "1 hour", seconds: 3600, unit: "h", amount: 1 },
  { id: "90d", label: "90 days", seconds: 90 * DAY_SECONDS, unit: "d", amount: 90 },
  { id: "180d", label: "180 days", seconds: 180 * DAY_SECONDS, unit: "d", amount: 180 },
  { id: "1y", label: "1 year", seconds: YEAR_SECONDS, unit: "y", amount: 1 },
  { id: "2y", label: "2 years", seconds: 2 * YEAR_SECONDS, unit: "y", amount: 2 },
  { id: "lifetime", label: "Lifetime", seconds: null },
] as const satisfies readonly DurationPreset[];

export function presetById(id: string): DurationPreset {
  const found = DURATION_PRESETS.find((preset) => preset.id === id);
  if (!found) {
    throw new LicenceSigningError(
      `Unknown duration "${id}". Choose one of ${DURATION_PRESETS.map((p) => p.id).join(", ")}.`,
    );
  }
  return found;
}

export interface IssueRequest {
  schoolCode: string;
  schoolName?: string;
  plan: LicencePlan;
  seats: number;
  duration: string;
  issuedTo?: string;
  notes?: string;
  /** Blank means no machine binding, which is what the CLI does today. */
  machineId?: string;
  licenceId?: string;
  issuedAt?: Date;
}

/**
 * Mints a pasteable licence key.
 *
 * `crypto.sign(null, …)` is how Node signs with an Ed25519 key; the algorithm
 * comes from the key, and passing a name would fail.
 */
export function issueLicence(
  request: IssueRequest,
  privateKeyPem: string,
): { key: string; payload: LicencePayload } {
  const schoolId = request.schoolCode.trim();
  if (!schoolId) {
    throw new LicenceSigningError("Give the school's code, for example GH-9558.");
  }
  if (!LICENCE_PLANS.includes(request.plan)) {
    throw new LicenceSigningError(`Plan must be one of ${LICENCE_PLANS.join(", ")}.`);
  }
  if (!Number.isInteger(request.seats) || request.seats <= 0) {
    throw new LicenceSigningError("A licence has to allow at least one seat.");
  }

  const preset = presetById(request.duration);
  const issuedAt = request.issuedAt ?? new Date();
  const expiresAt =
    preset.seconds === null
      ? null
      : new Date(issuedAt.getTime() + preset.seconds * 1000);

  const unsigned: LicencePayload = {
    v: LICENCE_VERSION,
    licence_id: request.licenceId?.trim() || crypto.randomUUID(),
    school_id: schoolId,
    school_name: request.schoolName?.trim() || schoolId,
    plan: request.plan,
    seats: request.seats,
    issued_at: formatInstant(issuedAt),
    expires_at: expiresAt ? formatInstant(expiresAt) : null,
    duration_label: durationLabel(preset.seconds, preset.unit, preset.amount),
    machine_id: request.machineId?.trim() || null,
    issued_to: request.issuedTo?.trim() ?? "",
    notes: request.notes?.trim() ?? "",
  };

  const signature = encodeBase64Url(
    ed25519Sign(null, canonicalBytes(unsigned), createPrivateKey(privateKeyPem)),
  );
  return {
    key: encodeKey({ ...unsigned, signature }),
    payload: { ...unsigned, signature },
  };
}

/** base64url of the whole payload, signature included — the pasteable key. */
export function encodeKey(payload: LicencePayload): string {
  if (!payload.signature) {
    throw new LicenceSigningError("This payload is not signed yet.");
  }
  // The CLI sorts `signature` in with everything else, so it lands between
  // "seats" and "v" — appending it last would produce a different string for
  // the same key.
  const fields: Record<string, unknown> = { ...sortFields(payload) };
  const withSignature: Record<string, unknown> = {
    ...fields,
    signature: payload.signature,
  };
  const sorted: Record<string, unknown> = {};
  for (const key of Object.keys(withSignature).sort()) {
    sorted[key] = withSignature[key];
  }
  return encodeBase64Url(Buffer.from(JSON.stringify(sorted), "utf8"));
}

/** Splits a key back into its payload without checking anything. */
export function decodeKey(key: string): Record<string, unknown> | null {
  const text = (key || "").trim().replace(/^["']|["']$/g, "");
  // A `.` means the older shared-secret format, which is not this scheme.
  if (!text || text.includes(".")) return null;
  try {
    const parsed = JSON.parse(decodeBase64Url(text).toString("utf8"));
    return parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export interface VerificationResult {
  ok: boolean;
  /** Why it failed, or a note such as an expiry the operator should know about. */
  note?: string;
  payload?: Record<string, unknown>;
}

/**
 * Checks a key against the public half the app ships, so the panel can answer
 * "will this activate?" before a school tries it — and explain a key that will
 * not, instead of only reporting it invalid.
 */
export function verifyLicence(
  key: string,
  publicKeyPem: string,
): VerificationResult {
  const payload = decodeKey(key);
  if (!payload) {
    return {
      ok: false,
      note:
        "That does not look like a licence key. Keys are one long line starting " +
        "with 'eyJ' — check nothing was cut off when copying.",
    };
  }

  const signature = payload.signature;
  if (typeof signature !== "string" || signature.length === 0) {
    return { ok: false, note: "This key is not signed.", payload };
  }
  if (payload.v !== LICENCE_VERSION) {
    return {
      ok: false,
      note: `This key is format version ${String(payload.v)}; the app reads version ${LICENCE_VERSION}.`,
      payload,
    };
  }

  let valid: boolean;
  try {
    valid = ed25519Verify(
      null,
      canonicalBytes(payload as unknown as LicencePayload),
      createPublicKey(publicKeyPem),
      decodeBase64Url(signature),
    );
  } catch (error) {
    return {
      ok: false,
      note: `This key could not be read: ${error instanceof Error ? error.message : String(error)}`,
      payload,
    };
  }
  if (!valid) {
    return {
      ok: false,
      note:
        "This key's signature does not check out. It was not issued with this " +
        "system's signing key — or it has been altered.",
      payload,
    };
  }

  const expiresAt = payload.expires_at;
  const expired =
    typeof expiresAt === "string" && new Date(expiresAt).getTime() <= Date.now();
  return {
    ok: true,
    payload,
    note: expired
      ? "The signature is valid but this key's term has already ended."
      : undefined,
  };
}
