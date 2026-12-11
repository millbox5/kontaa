/**
 * The panel's own session: a short-lived Python Admin API token sealed in an
 * httpOnly, sameSite=lax cookie that the browser can never read.
 *
 * ## Why seal it rather than store the token directly
 *
 * An Admin token is a bearer credential for the permissions granted to its user,
 * including `_superusers` itself. Handing one to the browser in any readable
 * form would make a single XSS a full takeover, so it is encrypted with
 * AES-256-GCM under `ADMIN_SESSION_SECRET` and only ever decrypted on the
 * server. The cookie is opaque, authenticated, and expires on its own schedule
 * independently of the backend token inside it.
 *
 * ## CSRF
 *
 * The session cookie is enough to authenticate a request, so mutating routes
 * additionally require an `x-kontaa-csrf` header that matches a value derived
 * from this session and mirrored in a readable cookie (double submit). A
 * cross-site page can send the cookie but cannot read it, so it cannot produce
 * the header.
 */

import {
  createCipheriv,
  createDecipheriv,
  createHmac,
  randomBytes,
  timingSafeEqual,
} from "node:crypto";

import {
  CSRF_COOKIE,
  CSRF_HEADER,
  SESSION_COOKIE,
} from "./tokens";
import { isProduction, sessionSecret } from "./env";

export { CSRF_COOKIE, CSRF_HEADER, SESSION_COOKIE };

/** How long a sealed session stays valid. The token inside may outlive it. */
export const SESSION_TTL_SECONDS = 8 * 60 * 60;

export interface SessionContents {
  /** The Python backend Admin token. Never leaves the server. */
  token: string;
  email: string;
  /** Unix seconds after which this cookie is worthless. */
  expiresAt: number;
}

export class SessionError extends Error {}

/**
 * Encrypts the session. Layout is `v1.<iv>.<tag>.<ciphertext>`, all base64url
 * without padding, so a cookie can be recognised and rejected cheaply.
 */
export function sealSession(contents: SessionContents): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", sessionSecret(), iv);
  const plaintext = Buffer.from(JSON.stringify(contents), "utf8");
  const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();
  return [
    "v1",
    iv.toString("base64url"),
    tag.toString("base64url"),
    encrypted.toString("base64url"),
  ].join(".");
}

/**
 * Decrypts a cookie value. Anything that is not exactly what we sealed — a
 * tampered byte, an old format, a secret rotation — comes back as null and the
 * caller treats it as signed out.
 */
export function openSession(sealed: string | undefined): SessionContents | null {
  if (!sealed) return null;
  const parts = sealed.split(".");
  if (parts.length !== 4 || parts[0] !== "v1") return null;

  let decipher;
  let decrypted: Buffer;
  try {
    decipher = createDecipheriv(
      "aes-256-gcm",
      sessionSecret(),
      Buffer.from(parts[1], "base64url"),
    );
    decipher.setAuthTag(Buffer.from(parts[2], "base64url"));
    decrypted = Buffer.concat([
      decipher.update(Buffer.from(parts[3], "base64url")),
      decipher.final(),
    ]);
  } catch {
    // GCM tag mismatch is the expected path for a forged cookie, not an error
    // worth logging; both mean "signed out".
    return null;
  }

  try {
    const parsed = JSON.parse(decrypted.toString("utf8")) as SessionContents;
    if (typeof parsed.token !== "string" || typeof parsed.email !== "string") return null;
    if (typeof parsed.expiresAt !== "number" || parsed.expiresAt * 1000 <= Date.now()) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

/** Builds a fresh session after the backend has verified password and 2FA. */
export function newSession(token: string, email: string): SessionContents {
  return {
    token,
    email: email.toLowerCase(),
    expiresAt: Math.floor(Date.now() / 1000) + SESSION_TTL_SECONDS,
  };
}

/** The CSRF value bound to this session; mirrored in a readable cookie. */
export function csrfForSession(sealed: string): string {
  return createHmac("sha256", sessionSecret())
    .update(`csrf:${sealed}`)
    .digest("hex");
}

export function csrfMatches(sealed: string | undefined, offered: string | undefined): boolean {
  if (!sealed || !offered) return false;
  const expected = Buffer.from(csrfForSession(sealed), "utf8");
  const given = Buffer.from(offered, "utf8");
  return expected.length === given.length && timingSafeEqual(expected, given);
}

/** Cookie flags shared by the session and CSRF cookies. */
export function cookieOptions(maxAgeSeconds: number, httpOnly: boolean) {
  return {
    path: "/",
    httpOnly,
    secure: secureCookies(),
    sameSite: "lax" as const,
    maxAge: maxAgeSeconds,
  };
}

/**
 * Whether cookies carry the `Secure` flag.
 *
 * On by default in a production build, which is right: an admin session over plain
 * HTTP is a superuser token on the wire. A panel deployed on a private network with
 * no TLS would otherwise refuse every cookie back and loop on the login screen, so
 * `ADMIN_INSECURE_COOKIES=1` drops the flag deliberately. Set it only where nobody
 * between the browser and the panel can read the traffic.
 */
function secureCookies(): boolean {
  return isProduction() && process.env.ADMIN_INSECURE_COOKIES !== "1";
}
