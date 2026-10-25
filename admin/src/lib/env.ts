/**
 * Server-side configuration for the panel.
 *
 * Nothing here is exposed to the browser: no `NEXT_PUBLIC_` names, and this
 * module is only imported from route handlers, proxy.ts and server components.
 * A missing value is reported as an actionable sentence rather than a stack
 * trace, because the first person to hit this is whoever deploys it.
 */

/** The PocketBase the shipped app talks to. See lib/core/config/env.dart:16. */
const DEFAULT_POCKETBASE_URL = "https://panel.pocketbase.kaascan.com";

/** Where the vendor's signing key sits in a development checkout. */
const DEFAULT_LICENCE_KEY_PATH = "../tools/rssms-license/keys/private.pem";

/** The public half that ships inside the app. */
const DEFAULT_LICENCE_PUBLIC_PATH = "../assets/keys/public.pem";

export class PanelConfigError extends Error {}

function required(name: string, hint: string): string {
  const value = process.env[name]?.trim();
  if (value) return value;
  throw new PanelConfigError(`${name} is not set. ${hint}`);
}

export function pocketbaseUrl(): string {
  const raw = process.env.PB_URL?.trim() || DEFAULT_POCKETBASE_URL;
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new PanelConfigError(`PB_URL "${raw}" is not a valid URL.`);
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") {
    throw new PanelConfigError(`PB_URL must be http(s); got "${url.protocol}".`);
  }
  // Trailing slash would double up in the SDK's path building.
  return url.toString().replace(/\/$/, "");
}

/** Email of the PocketBase superuser the panel signs in as. */
export function adminEmail(): string {
  return required(
    "PB_ADMIN_EMAIL",
    "Set it to the PocketBase superuser address the panel should use.",
  ).toLowerCase();
}

/**
 * Key material for sealing the session cookie. 32 bytes, hex or base64.
 *
 * A leaked secret lets anyone mint a valid admin cookie, so this refuses a
 * short value instead of padding one for convenience.
 */
export function sessionSecret(): Buffer {
  const raw = required(
    "ADMIN_SESSION_SECRET",
    "Generate one with `openssl rand -hex 32`.",
  );
  const bytes = decodeSecret(raw);
  if (bytes.length < 32) {
    throw new PanelConfigError(
      `ADMIN_SESSION_SECRET must be at least 32 bytes; got ${bytes.length}. ` +
        "Generate one with `openssl rand -hex 32`.",
    );
  }
  return bytes.subarray(0, 32);
}

function decodeSecret(raw: string): Buffer {
  if (/^[0-9a-fA-F]{64,}$/.test(raw)) return Buffer.from(raw, "hex");
  try {
    const decoded = Buffer.from(raw, "base64");
    if (decoded.length >= 32) return decoded;
  } catch {
    // fall through to the utf-8 branch
  }
  return Buffer.from(raw, "utf8");
}

/**
 * The Ed25519 private key that mints licence keys, in PEM form.
 *
 * Prefer `KONTAA_LICENCE_KEY_PEM` in production (inline secret, nothing on
 * disk). `KONTAA_LICENCE_KEY_PATH` is the development path and points at the
 * key `tools/rssms-license` already uses, which is the one whose public half is
 * bundled in the app as `assets/keys/public.pem`.
 */
export async function licenceSigningKey(): Promise<string> {
  const inline = process.env.KONTAA_LICENCE_KEY_PEM?.trim();
  if (inline) return normalizePem(inline);

  const path = process.env.KONTAA_LICENCE_KEY_PATH?.trim() || DEFAULT_LICENCE_KEY_PATH;
  const { readFile } = await import("node:fs/promises");
  let text: string;
  try {
    // A relative path is resolved against the working directory by Node itself;
    // wrapping it in resolve(process.cwd(), …) makes the bundler trace the whole
    // project into the standalone output. The ignore marker opts out of that on
    // purpose: this file is a secret mounted at runtime, and copying it into a
    // build artefact is the opposite of the point.
    text = await readFile(/* turbopackIgnore: true */ path, "utf8");
  } catch {
    throw new PanelConfigError(
      `No licence signing key found at "${path}". Set ` +
        "KONTAA_LICENCE_KEY_PEM (preferred) or KONTAA_LICENCE_KEY_PATH. The " +
        "matching public key is what the app bundles as assets/keys/public.pem.",
    );
  }
  if (!text.includes("PRIVATE KEY")) {
    throw new PanelConfigError(
      `"${path}" does not contain a PEM private key.`,
    );
  }
  return normalizePem(text);
}

/**
 * `openssl pkey` writes PKCS#8 ("PRIVATE KEY"); the CLI's `ssh-keygen -m PKCS8`
 * does too. Accept either and keep the armour the crypto module expects.
 */
function normalizePem(pem: string): string {
  const body = pem
    .split("\n")
    .filter((line) => !line.startsWith("Proc-Type") && !line.startsWith("DEK-Info"))
    .join("\n")
    .trim();
  return body.endsWith("\n") ? body : `${body}\n`;
}

/**
 * The public half the app bundles as `assets/keys/public.pem`.
 *
 * Only needed to answer "will this key activate?" before a school tries it, so
 * it is read separately from the signing key and could one day be served from a
 * machine that holds no private key at all.
 */
export async function licencePublicKey(): Promise<string> {
  const inline = process.env.KONTAA_LICENCE_PUBLIC_KEY_PEM?.trim();
  if (inline) return normalizePem(inline);

  const path =
    process.env.KONTAA_LICENCE_PUBLIC_KEY_PATH?.trim() || DEFAULT_LICENCE_PUBLIC_PATH;
  const { readFile } = await import("node:fs/promises");
  let text: string;
  try {
    text = await readFile(/* turbopackIgnore: true */ path, "utf8");
  } catch {
    throw new PanelConfigError(
      `No licence public key found at "${path}". Set ` +
        "KONTAA_LICENCE_PUBLIC_KEY_PEM or KONTAA_LICENCE_PUBLIC_KEY_PATH to the " +
        "half that matches the signing key.",
    );
  }
  if (!text.includes("PUBLIC KEY")) {
    throw new PanelConfigError(`"${path}" does not contain a PEM public key.`);
  }
  return normalizePem(text);
}

/** True when the panel is running in production, for cookie flags. */
export function isProduction(): boolean {
  return process.env.NODE_ENV === "production";
}


/**
 * Where the server-managed licensing authority runs.
 *
 * Empty means the panel stays on offline Ed25519 keys. When set, issuing a
 * licence creates single-use codes on that server instead of minting a local
 * key, and the registry on this page is supplemented by the server list.
 */
export function licenceServerUrl(): string | null {
  const raw = process.env.LICENCE_SERVER_URL?.trim();
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new PanelConfigError(`LICENCE_SERVER_URL "${raw}" is not a valid URL.`);
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") {
    throw new PanelConfigError(
      `LICENCE_SERVER_URL must be http(s); got "${url.protocol}".`,
    );
  }
  return url.toString().replace(/\/$/, "");
}

export function licenceServerConfigured(): boolean {
  return Boolean(process.env.LICENCE_SERVER_URL?.trim());
}

/** Shared secret the panel presents to the licensing admin API. */
export function licenceAdminToken(): string {
  return required(
    "LICENCE_ADMIN_TOKEN",
    "Set it to the same value as LICENCE_ADMIN_TOKEN on the licensing server.",
  );
}
