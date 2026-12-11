/**
 * The one gate every authenticated route goes through.
 *
 * A route handler that forgets to check authorization is a remote code path for
 * anonymous record edits, so nothing here is optional: `requireAdmin` returns a
 * PocketBase client that is already carrying the superuser token, and there is
 * no other way to get one.
 */

import type PocketBase from "pocketbase";

import { clientForToken, pocketbaseMessage } from "./pocketbase";
import {
  CSRF_HEADER,
  SESSION_COOKIE,
  csrfMatches,
  openSession,
} from "./session";

export class Forbidden extends Error {
  constructor(readonly status: number, readonly detail: string) {
    super(detail);
    this.name = "Forbidden";
  }
}

export interface AdminContext {
  pb: PocketBase;
  email: string;
}

export interface AdminIdentity {
  email: string;
}

function readCookie(request: Request, name: string): string | undefined {
  const header = request.headers.get("cookie");
  if (!header) return undefined;
  for (const part of header.split(/;\s*/)) {
    const index = part.indexOf("=");
    if (index < 0) continue;
    if (part.slice(0, index) === name) {
      return decodeURIComponent(part.slice(index + 1));
    }
  }
  return undefined;
}

/**
 * Verifies the session, and for anything that changes state the CSRF pairing.
 *
 * Reads the sealed cookie, opens it, and requires the `x-kontaa-csrf` header to
 * match a value derived from that same cookie. A cross-site form can carry the
 * cookie but cannot read it, so it cannot produce the header.
 */
function requireAdminSession(
  request: Request,
  mutating: boolean,
): NonNullable<ReturnType<typeof openSession>> {
  const sealed = readCookie(request, SESSION_COOKIE);
  const session = openSession(sealed);
  if (!session) {
    throw new Forbidden(401, "Sign in to use the panel.");
  }
  if (mutating && !csrfMatches(sealed, request.headers.get(CSRF_HEADER) ?? undefined)) {
    throw new Forbidden(403, "This request did not come from the panel.");
  }
  return session;
}

export function requireAdminIdentity(request: Request, mutating = false): AdminIdentity {
  const session = requireAdminSession(request, mutating);
  return { email: session.email };
}

export function requireAdmin(request: Request, mutating = false): AdminContext {
  const session = requireAdminSession(request, mutating);
  return { pb: clientForToken(session.token), email: session.email };
}

/**
 * A JSON response that says "do not store this".
 *
 * Every panel payload is either a licence key or somebody's account, so a
 * shared cache or a proxy keeping one is a leak.
 */
export function json(data: unknown, init: ResponseInit = {}): Response {
  const headers = new Headers(init.headers);
  headers.set("cache-control", "no-store");
  return Response.json(data, { ...init, headers });
}

/** Uniform JSON errors, so a client never has to guess a shape. */
export function jsonError(error: unknown): Response {
  if (error instanceof Forbidden) {
    return json({ error: error.detail }, { status: error.status });
  }
  // A dead superuser token reaches a route handler as PocketBase's own 401. The
  // layout already redirects on page loads; this is the same answer for a click.
  if ((error as { status?: number } | null)?.status === 401) {
    return json(
      { error: "The saved PocketBase session is no longer valid. Sign in again." },
      { status: 401 },
    );
  }
  const message =
    error instanceof Error && error.message ? error.message : "Something went wrong.";
  // A PocketBase SDK failure often carries the server's own words, which are the
  // useful ones; anything else stays generic so a stack trace never reaches a
  // browser. The field-level `data` is folded in too, because PocketBase's own
  // `message` is a fixed sentence and the reason lives next to it.
  const detail = pocketbaseMessage(error, message);
  const status = /404|not found/i.test(detail) ? 404 : 400;
  return json({ error: detail }, { status });
}

/** The `id` a confirmation must name before a destructive route will act. */
export function requireConfirmation(body: Record<string, unknown>, expected: string): void {
  const given = typeof body.confirm === "string" ? body.confirm.trim() : "";
  if (given !== expected) {
    throw new Forbidden(
      400,
      `Type "${expected}" to confirm this. The panel will not act on a guess.`,
    );
  }
}
