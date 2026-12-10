import { backendAdminRequest, backendError } from "@/lib/admin-backend";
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
  try {
    const body: unknown = await request.json();
    const result = await backendAdminRequest("/api/v1/admin/auth/login/verify", {
      method: "POST",
      body,
    });
    const payload = result.data as { token?: unknown; account?: { email?: unknown } };
    if (typeof payload.token !== "string" || typeof payload.account?.email !== "string") {
      return NextResponse.json({ error: "The backend returned an invalid Admin session." }, { status: 502 });
    }
    const sealed = sealSession(newSession(payload.token, payload.account.email));
    const response = NextResponse.json({ ok: true, next: "/overview" });
    response.cookies.set(SESSION_COOKIE, sealed, cookieOptions(SESSION_TTL_SECONDS, true));
    response.cookies.set(
      CSRF_COOKIE,
      csrfForSession(sealed),
      cookieOptions(SESSION_TTL_SECONDS, false),
    );
    return response;
  } catch (error) {
    const result = backendError(error);
    return NextResponse.json({ error: result.message }, { status: result.status });
  }
}
