/**
 * Clearing every test record, on both stores the product uses.
 *
 * PocketBase holds the synced school data, accounts, devices and the panel's
 * own licence registry; the FastAPI licensing service holds server-managed
 * licences, codes, payments and its audit trail. A go-live reset has to touch
 * both or the next school inherits the last one's test licences.
 *
 * What survives on purpose:
 *
 * * PocketBase superusers — deleting them would lock the operator out;
 * * `kontaa_admin_actions` is cleared and then immediately given one entry
 *   describing this wipe, so the trail starts with the act that reset it;
 * * backups on the PocketBase host — the safety net for a mistaken click;
 * * app releases and `plans` on the licensing server — configuration, not data.
 */

import type PocketBase from "pocketbase";

import { licenceServerConfigured } from "./env";
import { call } from "./licence/server";
import {
  ADMIN_ACTIONS_COLLECTION,
  EXPORT_ORDER,
  LICENCES_COLLECTION,
  SYNC_COLLECTIONS,
} from "./pocketbase";
import {
  TRUNCATE_CONFIRMATION,
  type CollectionTally,
  type CollectionTotal,
} from "./system-shared";

/**
 * Collections in deletion order: children before parents, so a relation never
 * holds a row back. `EXPORT_ORDER` is the restore order, so reversing it is the
 * same dependency graph read backwards. `schools` comes last because everything
 * else points at a tenant. Sessions go first: they reference users and schools
 * and are not part of an export, but they are still somebody's data.
 */
export const TRUNCATE_COLLECTIONS: readonly string[] = [
  "user_sessions",
  ...[...EXPORT_ORDER].reverse(),
  "schools",
  LICENCES_COLLECTION,
  ADMIN_ACTIONS_COLLECTION,
];

const COUNTABLE_COLLECTIONS: readonly string[] = [
  ...SYNC_COLLECTIONS,
  "user_sessions",
  LICENCES_COLLECTION,
  ADMIN_ACTIONS_COLLECTION,
];

/** How many records the page will remove, for the summary before the button. */
export async function tallyCollections(pb: PocketBase): Promise<CollectionTotal[]> {
  return Promise.all(
    COUNTABLE_COLLECTIONS.map(async (collection) => ({
      collection,
      count: await countRecords(pb, collection),
    })),
  );
}

async function countRecords(pb: PocketBase, collection: string): Promise<number> {
  try {
    const page = await pb.collection(collection).getList(1, 1, { fields: "id" });
    return page.totalItems;
  } catch (error) {
    // A collection the app has not created yet is empty, not a failure.
    if (isMissing(error)) return 0;
    throw error;
  }
}

/** Deletes every record, one page at a time, then proves nothing is left. */
export async function truncatePocketBase(pb: PocketBase): Promise<CollectionTally[]> {
  const tallies: CollectionTally[] = [];
  for (const collection of TRUNCATE_COLLECTIONS) {
    tallies.push({ collection, deleted: await deleteCollection(pb, collection) });
  }

  const left = await remainingCollections(pb);
  if (left.length) {
    throw new Error(
      `The wipe stopped before emptying ${left.join(", ")}. Run it again; ` +
        "collections already cleared cost nothing.",
    );
  }
  return tallies;
}

/** A post-wipe read, so a delete PocketBase quietly refused cannot pass as done. */
async function remainingCollections(pb: PocketBase): Promise<string[]> {
  const left: string[] = [];
  for (const collection of TRUNCATE_COLLECTIONS) {
    if ((await countRecords(pb, collection)) > 0) left.push(collection);
  }
  return left;
}

/** Small enough that the server is not asked to delete a thousand rows at once. */
const DELETE_CHUNK = 25;

async function deleteCollection(pb: PocketBase, collection: string): Promise<number> {
  let deleted = 0;
  for (;;) {
    let page;
    try {
      page = await pb.collection(collection).getList(1, DELETE_CHUNK, { fields: "id" });
    } catch (error) {
      if (isMissing(error)) return deleted;
      throw error;
    }
    if (page.items.length === 0) return deleted;
    await Promise.all(
      page.items.map(async (row) => {
        try {
          await pb.collection(collection).delete(row.id);
        } catch (error) {
          // A record already removed by a concurrent wipe is not a failure.
          if (!isMissing(error)) throw error;
        }
      }),
    );
    deleted += page.items.length;
  }
}

/**
 * Clears the licensing server: licences, codes, devices, payments, coupons and
 * the synced mirror tables. Null means the panel is running without one.
 */
export async function truncateServer(
  actor: string,
  note = "",
): Promise<Record<string, number> | null> {
  if (!licenceServerConfigured()) return null;
  const payload = await call<{ deleted: Record<string, number> }>(
    "/api/v1/admin/system/truncate",
    { body: { confirm: TRUNCATE_CONFIRMATION, note }, actor },
  );
  return payload.deleted;
}

function isMissing(error: unknown): boolean {
  return (error as { status?: number } | null)?.status === 404;
}
