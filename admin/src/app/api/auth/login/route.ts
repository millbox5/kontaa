/**
 * Signs the panel in as the PocketBase superuser.
 *
 * The email is not accepted from the form: it comes from `PB_ADMIN_EMAIL`, so a
 * stolen password for any other account buys nothing, and an operator cannot be
 * talked into authenticating as something else.
 */

import { signInAsAdmin } from "@/lib/pocketbase";
import { clientKey, inspect, recordFailure, recordSuccess } from "@/lib/rate-limit";
import { adminEmail } from "@/lib/env";
import {
  CSRF_COOKIE,
  SESSION_COOKIE,
  SESSION_TTL_SECONDS,
  cookieOptions,
  csrfForSession,
  newSession,
  sealSession,
} from "@/lib/session";
import { NextResponse } from "next/server";

export async function POST(request: Request) {
  const key = clientKey(request);

  const locked = inspect(key);
  if (locked.locked) {
    return NextResponse.json(
      {
        error: `Too many failed attempts. Try again in ${locked.retryAfter} seconds.`,
      },
      { status: 429 },
    );
  }

  let password = "";
  try {
    const body = (await request.json()) as { password?: unknown };
    password = typeof body.password === "string" ? body.password : "";
  } catch {
    return NextResponse.json({ error: "Send the password in a JSON body." }, { status: 400 });
  }

  if (!password) {
    return NextResponse.json({ error: "Enter the password." }, { status: 400 });
  }

  let token: string;
  try {
    token = await signInAsAdmin(password);
  } catch {
    const state = recordFailure(key);
    return NextResponse.json(
      {
        error: state.locked
          ? "Wrong password too many times. This address is locked out for 15 minutes."
          : `That password was not accepted. ${state.attemptsLeft} attempt${state.attemptsLeft === 1 ? "" : "s"} left.`,
      },
      { status: 401 },
    );
  }

  if (!token) {
    return NextResponse.json(
      { error: "PocketBase authenticated without returning a token." },
      { status: 502 },
    );
  }

  recordSuccess(key);

  const session = newSession(token, adminEmail());
  const sealed = sealSession(session);
  const response = NextResponse.json({ ok: true, next: "/licences" });
  // These cookies travel between the browser and the panel only, so the panel's
  // own scheme decides `secure` — the PocketBase URL has nothing to do with it.
  response.cookies.set(SESSION_COOKIE, sealed, cookieOptions(SESSION_TTL_SECONDS, true));
  response.cookies.set(CSRF_COOKIE, csrfForSession(sealed), cookieOptions(SESSION_TTL_SECONDS, false));
  return response;
}
