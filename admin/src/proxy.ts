/**
 * Guards the panel's pages before they render.
 *
 * Next.js 16 renamed this file convention from `middleware` to `proxy`
 * (`node_modules/next/dist/docs/.../proxy.md:11`). It runs on the Node runtime,
 * which is what lets it open the AES-GCM session cookie here.
 *
 * This is a convenience gate — the real check is `requireAdmin` in every route
 * handler, because data mutations go through those, not through a page render.
 */

import { NextResponse, type NextRequest } from "next/server";

import { PanelConfigError } from "./lib/env";
import { SESSION_COOKIE, openSession } from "./lib/session";

export function proxy(request: NextRequest) {
  let sealed: string | undefined;
  try {
    sealed = request.cookies.get(SESSION_COOKIE)?.value;
  } catch {
    return NextResponse.next();
  }

  let session;
  try {
    session = openSession(sealed);
  } catch (error) {
    // A missing or too-short ADMIN_SESSION_SECRET is a deployment mistake, and
    // silently bouncing the operator to a login form they can never complete
    // would hide it. Say what is wrong instead.
    if (error instanceof PanelConfigError) {
      return new Response(`Panel not configured: ${error.message}`, { status: 500 });
    }
    throw error;
  }

  if (!session) {
    const url = new URL("/login", request.url);
    url.searchParams.set("next", `${request.nextUrl.pathname}${request.nextUrl.search}`);
    return NextResponse.redirect(url);
  }
  return NextResponse.next();
}

export const config = {
  // Everything that is not the login page, an API route (which authorizes
  // itself), or a static asset.
  matcher: [
    "/((?!api|login|logout|share/|_next/|favicon.ico|robots.txt|fonts/|.*\\.[\\w$]+$).*)",
  ],
};
