/**
 * Server-side PocketBase access.
 *
 * The browser never talks to PocketBase and never holds its token: every call
 * goes through a route handler that reads the sealed session cookie first. That
 * keeps the superuser credential on the server and makes the audit trail
 * impossible for a client to skip.
 */

import PocketBase from "pocketbase";

import { adminEmail, pocketbaseUrl } from "./env";

/**
 * Collections the panel reads. These are the 14 the app syncs; see
 * `pb_hooks/sync.js:14-26` for the authoritative list.
 */
export const SYNC_COLLECTIONS = [
  "roles",
  "categories",
  "stores",
  "suppliers",
  "items",
  "users",
  "requisitions",
  "requisition_lines",
  "stock_takes",
  "stock_take_lines",
  "stock_movements",
  "schools",
  "school_users",
  "sync_devices",
] as const;

/**
 * Order that a restore can apply: parents before children, so a foreign key
 * never points at a row that has not arrived yet. Mirrors the dependency order
 * `pb_hooks/sync.js` resolves relations in.
 */
export const EXPORT_ORDER = [
  "roles",
  "categories",
  "stores",
  "suppliers",
  "items",
  "users",
  "requisitions",
  "requisition_lines",
  "stock_takes",
  "stock_take_lines",
  "stock_movements",
  "school_users",
  "sync_devices",
] as const;

/** The panel's own registry of issued licence keys. Created on first use. */
export const LICENCES_COLLECTION = "licences";
/** Append-only record of everything an operator did through this panel. */
export const ADMIN_ACTIONS_COLLECTION = "admin_actions";

export type UnknownRecord = Record<string, unknown> & { id: string };

export function clientForToken(token: string): PocketBase {
  const pb = new PocketBase(pocketbaseUrl());
  // Server-side calls have no UI to cancel; without this the SDK aborts a
  // request as soon as another one starts, which reads as a flaky panel.
  pb.autoCancellation(false);
  pb.authStore.save(token, null);
  return pb;
}

/** The sealed token in the cookie is no longer accepted by the server. */
export class StaleAdminToken extends Error {
  constructor() {
    super("The saved PocketBase session is no longer valid.");
  }
}

/**
 * One cheap authenticated round trip that answers "does this token still work?".
 *
 * A superuser token stops working when the operator changes their password, and
 * every panel page would then fail deep inside a list call and come back as a
 * bare 500. Asking up front turns that into a redirect to the login screen.
 *
 * A 404 counts as valid: PocketBase authenticates before it resolves the
 * collection name, so an unknown collection means the token was accepted.
 */
export async function assertAdminTokenLive(pb: PocketBase): Promise<void> {
  let status: number | undefined;
  try {
    await pb.send("/api/collections/_superusers", {});
    return;
  } catch (error) {
    status = (error as { status?: number } | null)?.status;
  }
  if (status === 404) return;
  if (status === 400 || status === 401 || status === 403) throw new StaleAdminToken();
  throw new Error(
    `The panel could not reach PocketBase at ${pocketbaseUrl()}. ` +
      (status ? `It answered ${status}.` : "The request did not complete."),
  );
}

/**
 * Signs in as the PocketBase superuser and returns the raw token.
 *
 * `_superusers` is the collection name from PocketBase 0.23 on, which is what
 * this deployment runs (`lib/data/remote/pocketbase_realtime.dart:101`).
 */
export async function signInAsAdmin(password: string): Promise<string> {
  const pb = new PocketBase(pocketbaseUrl());
  pb.autoCancellation(false);
  const record = await pb.collection("_superusers").authWithPassword(adminEmail(), password);
  return record.token ?? "";
}

/**
 * Reads every page of a collection for one school.
 *
 * PocketBase exposes no export endpoint, so a school backup is a walk over the
 * collections with a `school` filter. The relation field holds a record id, and
 * `schools.code` is what an operator types, so the school is looked up first.
 */
export async function fetchAllForSchool(
  pb: PocketBase,
  collection: string,
  schoolId: string,
): Promise<UnknownRecord[]> {
  const rows: UnknownRecord[] = [];
  const perPage = 500;
  let page = 1;
  for (;;) {
    const list = await pb.collection(collection).getList<UnknownRecord>(page, perPage, {
      filter: pbFilter("school", schoolId),
      sort: "-created",
    });
    rows.push(...list.items);
    if (!list.items.length || rows.length >= list.totalItems) break;
    page += 1;
    if (page > 200) break; // a school with 100k rows is not a backup, it is an outage
  }
  return rows;
}

/**
 * Escapes a value for a PocketBase filter string.
 *
 * Filters are a tiny query language, not bound parameters, so a school code
 * containing a quote would otherwise change the query's meaning. This is the
 * only place a value enters one.
 */
export function pbFilter(field: string, value: string): string {
  return `${field} = '${value.replace(/\\/g, "\\\\").replace(/'/g, "\\'")}'`;
}

/** Same escaping for the `in` form, which takes a list. */
export function pbFilterIn(field: string, values: string[]): string {
  return `${field} in [${values.map((v) => `'${v.replace(/\\/g, "\\\\").replace(/'/g, "\\'")}'`).join(",")}]`;
}
