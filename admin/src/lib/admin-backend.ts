import { licenceServerUrl } from "./env";
import { CSRF_HEADER, SESSION_COOKIE, csrfMatches, openSession } from "./session";

export class AdminBackendError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
    this.name = "AdminBackendError";
  }
}

export async function backendAdminRequest(
  path: string,
  init: { method?: string; body?: unknown; token?: string } = {},
): Promise<{ data: unknown; status: number }> {
  const base = licenceServerUrl();
  if (!base) {
    throw new AdminBackendError(503, "Set LICENCE_SERVER_URL to the Python backend.");
  }
  const response = await fetch(`${base}${path}`, {
    method: init.method ?? (init.body === undefined ? "GET" : "POST"),
    headers: {
      accept: "application/json",
      ...(init.body === undefined ? {} : { "content-type": "application/json" }),
      ...(init.token ? { authorization: `Bearer ${init.token}` } : {}),
    },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
    cache: "no-store",
  });
  const text = await response.text();
  let data: unknown = {};
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = { detail: text.slice(0, 300) };
    }
  }
  if (!response.ok) {
    const body = data as { detail?: unknown; message?: unknown } | null;
    const message =
      typeof body?.detail === "string"
        ? body.detail
        : typeof body?.message === "string"
          ? body.message
          : `The Python backend replied ${response.status}.`;
    throw new AdminBackendError(response.status, message);
  }
  return { data, status: response.status };
}

export function backendError(error: unknown): { status: number; message: string } {
  if (error instanceof AdminBackendError) {
    return { status: error.status, message: error.message };
  }
  return {
    status: 502,
    message: error instanceof Error ? error.message : "The Python backend could not be reached.",
  };
}

export async function authorizedAdminRequest(
  request: Request,
  path: string,
  init: { method?: string; body?: unknown } = {},
): Promise<{ data: unknown; status: number }> {
  const sealed = requestCookie(request, SESSION_COOKIE);
  const session = openSession(sealed);
  if (!session) throw new AdminBackendError(401, "Sign in to use the control panel.");
  const method = init.method ?? (init.body === undefined ? "GET" : "POST");
  if (method !== "GET" && !csrfMatches(sealed, request.headers.get(CSRF_HEADER) ?? undefined)) {
    throw new AdminBackendError(403, "This request did not come from the panel.");
  }
  return backendAdminRequest(path, { ...init, method, token: session.token });
}

function requestCookie(request: Request, name: string): string | undefined {
  const header = request.headers.get("cookie");
  if (!header) return undefined;
  for (const part of header.split(/;\s*/)) {
    const index = part.indexOf("=");
    if (index >= 0 && part.slice(0, index) === name) {
      return decodeURIComponent(part.slice(index + 1));
    }
  }
  return undefined;
}
