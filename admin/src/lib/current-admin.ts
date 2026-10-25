/**
 * Session access for server components.
 *
 * `requireAdmin` in `auth.ts` takes a `Request` because a route handler has one.
 * A server component does not, so this reads the same sealed cookie through
 * `cookies()` and hands back an already-authenticated client. Both paths accept
 * only that cookie, so there is exactly one way to be signed in.
 */

import { redirect } from "next/navigation";
import { cookies } from "next/headers";
import type PocketBase from "pocketbase";

import { clientForToken } from "./pocketbase";
import { SESSION_COOKIE, openSession } from "./session";

export interface AdminSession {
  pb: PocketBase;
  email: string;
}

export async function currentAdmin(): Promise<AdminSession> {
  const store = await cookies();
  const session = openSession(store.get(SESSION_COOKIE)?.value);
  if (!session) redirect("/login");
  return { pb: clientForToken(session.token), email: session.email };
}
