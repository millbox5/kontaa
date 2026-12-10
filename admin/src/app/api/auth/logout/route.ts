/** Ends the session by dropping both cookies. */

import {
  CSRF_COOKIE,
  SESSION_COOKIE,
  cookieOptions,
  openSession,
} from "@/lib/session";
import { backendAdminRequest } from "@/lib/admin-backend";
import { cookies } from "next/headers";
import { NextResponse } from "next/server";

export async function POST() {
  const store = await cookies();
  const session = openSession(store.get(SESSION_COOKIE)?.value);
  if (session) {
    try {
      await backendAdminRequest("/api/v1/admin/auth/logout", {
        method: "POST",
        token: session.token,
        body: {},
      });
    } catch {
      // The local sealed cookie is cleared even if the backend is offline.
    }
  }
  const response = NextResponse.json({ ok: true, next: "/login" });
  for (const name of [SESSION_COOKIE, CSRF_COOKIE]) {
    response.cookies.set(name, "", cookieOptions(0, name === SESSION_COOKIE));
  }
  return response;
}
