/**
 * Browser-side fetch wrapper.
 *
 * Every mutating call needs the CSRF header that pairs with the readable
 * `kontaa_csrf` cookie (`src/lib/session.ts`). Doing it here once means no
 * screen can forget it.
 */

import { CSRF_COOKIE, CSRF_HEADER } from "./tokens";

export { CSRF_HEADER };

export class ApiError extends Error {}

/** The CSRF token mutating requests must send (see `src/lib/session.ts`). */
export function csrfToken(): string {
  const match = document.cookie.match(new RegExp(`(?:^|; )${CSRF_COOKIE}=([^;]*)`));
  return match ? decodeURIComponent(match[1]) : "";
}

export async function api<T = Record<string, unknown>>(
  path: string,
  init: { method?: string; body?: unknown } = {},
): Promise<T> {
  const method = init.method ?? (init.body === undefined ? "GET" : "POST");
  const response = await fetch(path, {
    method,
    headers: {
      accept: "application/json",
      ...(init.body === undefined ? {} : { "content-type": "application/json" }),
      ...(method === "GET" ? {} : { [CSRF_HEADER]: csrfToken() }),
    },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
    cache: "no-store",
  });

  const text = await response.text();
  const payload = text ? safeParse(text) : {};

  if (!response.ok) {
    const message =
      typeof payload === "object" && payload && "error" in payload
        ? String((payload as { error: unknown }).error)
        : `The panel replied ${response.status}.`;
    throw new ApiError(message);
  }
  return payload as T;
}

function safeParse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return { error: text.slice(0, 300) };
  }
}
