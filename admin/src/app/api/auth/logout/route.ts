/** Ends the session by dropping both cookies. */

import {
  CSRF_COOKIE,
  SESSION_COOKIE,
  cookieOptions,
} from "@/lib/session";
import { NextResponse } from "next/server";

export async function POST() {
  const response = NextResponse.json({ ok: true, next: "/login" });
  for (const name of [SESSION_COOKIE, CSRF_COOKIE]) {
    response.cookies.set(name, "", cookieOptions(0, name === SESSION_COOKIE));
  }
  return response;
}
