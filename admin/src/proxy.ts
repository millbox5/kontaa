/**
 * Guards the panel's pages before they render.
 *
 * Next.js 16 renamed this file convention from `middleware` to `proxy`
 * (`node_modules/next/dist/docs/.../proxy.md:11`). It runs on the Node runtime,
 * which is what lets it open the AES-GCM session cookie here.
 *
 * The proxy validates the backend session and limits access to routes already
 * migrated to Python/MySQL. Legacy PocketBase-backed routes stay unavailable
 * until their handlers are migrated as well.
 */

import { NextResponse, type NextRequest } from "next/server";

import { PanelConfigError } from "./lib/env";
import { backendAdminRequest, backendError } from "./lib/admin-backend";
import { SESSION_COOKIE, openSession } from "./lib/session";

export async function proxy(request: NextRequest) {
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

  const isApi = request.nextUrl.pathname.startsWith("/api/");
  if (!session) {
    if (isApi) {
      return NextResponse.json({ error: "Sign in to use the control panel." }, { status: 401 });
    }
    const url = new URL("/login", request.url);
    url.searchParams.set("next", `${request.nextUrl.pathname}${request.nextUrl.search}`);
    return NextResponse.redirect(url);
  }
  if (isApi) {
    if (!isMigratedPath(request.nextUrl.pathname, true)) {
      return NextResponse.json(
        { error: "This panel feature is not available during the backend migration." },
        { status: 404 },
      );
    }
    return (await authorizeRequest(session.token, request.nextUrl.pathname, true)) ?? NextResponse.next();
  }
  if (!isMigratedPath(request.nextUrl.pathname, false)) {
    return new Response("Not Found", { status: 404 });
  }
  const denied = await authorizeRequest(session.token, request.nextUrl.pathname, false);
  if (denied) {
    if (denied.status === 401) {
      const url = new URL("/login?reason=expired", request.url);
      return NextResponse.redirect(url);
    }
    if (denied.status === 403) {
      return NextResponse.redirect(new URL("/overview", request.url));
    }
    return new Response(await denied.text(), { status: denied.status });
  }
  return NextResponse.next();
}

function isMigratedPath(path: string, api: boolean): boolean {
  if (api) {
    if (path === "/api/licences" || path === "/api/licences/server") return true;
    if (path === "/api/issues/count" || /^\/api\/issues\/\d+\/status$/u.test(path)) return true;
    return [
      "/api/team",
      "/api/access",
      "/api/android-rollout",
      "/api/content",
      "/api/coupons",
      "/api/fleet",
      "/api/google-drive",
      "/api/payments",
      "/api/plans",
      "/api/play",
      "/api/records",
      "/api/releases",
      "/api/settings/smtp",
      "/api/export/school",
    ].some((base) => path === base || path.startsWith(`${base}/`));
  }
  return [
    "/",
    "/overview",
    "/office",
    "/team",
    "/accounts",
    "/android-install",
    "/backups",
    "/content",
    "/devices",
    "/feedback",
    "/issues",
    "/licences",
    "/payments",
    "/plans",
    "/play",
    "/releases",
    "/records",
    "/rollout",
    "/schools",
    "/settings",
  ].some((base) => path === base || path.startsWith(`${base}/`));
}

export const config = {
  // Public authentication endpoints are excluded from the protected API matcher.
  matcher: [
    "/((?!api|login|accept-invite|logout|share/|privacy|guide|_next/|favicon.ico|robots.txt|fonts/|.*\\.[\\w$]+$).*)",
    "/api/((?!auth/login(?:/verify)?|auth/setup(?:/.*)?|auth/invite/accept|auth/logout).*)",
  ],
};

function permissionForPath(path: string): string | null {
  if (path === "/overview" || path === "/api/overview") return null;
  const route = path.replace(/^\/api(?=\/)/u, "");
  if (route.startsWith("/team")) return "team.manage";
  if (route.startsWith("/google-drive") || route.startsWith("/backups") || route.startsWith("/export")) {
    return "backups.manage";
  }
  if (route.startsWith("/content") || route.startsWith("/feedback")) return "content.manage";
  if (route.startsWith("/releases")) return "releases.manage";
  if (route.startsWith("/android-rollout") || route.startsWith("/android-install") || route.startsWith("/rollout")) {
    return "fleet.manage";
  }
  if (route.startsWith("/play")) return "play.manage";
  if (route.startsWith("/fleet")) return "fleet.manage";
  if (route.startsWith("/records")) return "records.manage";
  if (route.startsWith("/accounts") || route.startsWith("/access")) return "accounts.manage";
  if (route.startsWith("/schools")) return "schools.manage";
  if (route.startsWith("/devices") || route.startsWith("/office")) return "devices.manage";
  if (route.startsWith("/licences")) return "licences.manage";
  if (route.startsWith("/plans")) return "plans.manage";
  if (route.startsWith("/coupons") || route.startsWith("/payments")) return "payments.manage";
  if (route.startsWith("/issues")) return "issues.manage";
  if (route.startsWith("/settings")) return "settings.manage";
  if (route.startsWith("/danger") || route.startsWith("/system")) return "system.manage";
  return "overview.view";
}

async function authorizeRequest(
  token: string,
  path: string,
  api: boolean,
): Promise<NextResponse | null> {
  try {
    const result = await backendAdminRequest("/api/v1/admin/auth/me", { token });
    const payload = result.data as { account?: { permissions?: string[]; isOwner?: boolean } };
    const permission = permissionForPath(path);
    if (
      permission &&
      !payload.account?.isOwner &&
      !payload.account?.permissions?.includes("*") &&
      !payload.account?.permissions?.includes(permission)
    ) {
      return NextResponse.json({ error: "You do not have permission to do that." }, { status: 403 });
    }
    return null;
  } catch (error) {
    const result = backendError(error);
    if (api) {
      return NextResponse.json(
        { error: result.status === 401 ? "Your Admin session expired. Sign in again." : result.message },
        { status: result.status },
      );
    }
    return new NextResponse(result.message, { status: result.status });
  }
}
