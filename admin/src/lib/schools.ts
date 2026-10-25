/**
 * Schools, and the per-school export that stands in for a server backup.
 *
 * PocketBase has no export endpoint, so a school's data is a walk: resolve the
 * school, then page through every collection with a `school` filter. The sync
 * hook stamps that field onto every record it writes (`applySchool`,
 * `pb_hooks/sync.js:229`), including child rows such as requisition lines, which
 * is what makes one filter enough.
 *
 * The order is not cosmetic: a restore that inserts lines before their parents
 * trips the relation checks, so `EXPORT_ORDER` puts parents first.
 */

import type PocketBase from "pocketbase";

import {
  EXPORT_ORDER,
  SYNC_COLLECTIONS,
  fetchAllForSchool,
  pbFilter,
  type UnknownRecord,
} from "./pocketbase";

export interface SchoolRow extends UnknownRecord {
  name?: string;
  code?: string;
}

export async function listSchools(pb: PocketBase): Promise<SchoolRow[]> {
  const list = await pb.collection("schools").getList<SchoolRow>(1, 200, { sort: "name" });
  return list.items;
}

/**
 * Accepts what an operator types — a code like `GH-9558` — or a record id from a
 * link, and returns the school or nothing.
 */
export async function resolveSchool(
  pb: PocketBase,
  codeOrId: string,
): Promise<SchoolRow | null> {
  const wanted = codeOrId.trim();
  if (!wanted) return null;
  try {
    return await pb.collection("schools").getOne<SchoolRow>(wanted);
  } catch {
    // Not an id; fall through to a code lookup.
  }
  const list = await pb.collection("schools").getList<SchoolRow>(1, 2, {
    filter: pbFilter("code", wanted),
  });
  return list.items[0] ?? null;
}

export interface SchoolExport {
  exportedAt: string;
  schoolCode: string;
  school: UnknownRecord | null;
  counts: Record<string, number>;
  collections: Record<string, UnknownRecord[]>;
}

/**
 * Reads one school's rows out of every synced collection.
 *
 * `counts` is in the payload on purpose: an operator can compare those numbers
 * against what the school's dashboard shows, which is how a restore is checked
 * before it is trusted.
 */
export async function exportSchool(
  pb: PocketBase,
  school: SchoolRow,
): Promise<SchoolExport> {
  const collections: Record<string, UnknownRecord[]> = {};
  const counts: Record<string, number> = {};
  for (const name of EXPORT_ORDER) {
    const rows = await fetchAllForSchool(pb, name, school.id);
    collections[name] = rows;
    counts[name] = rows.length;
  }
  return {
    exportedAt: new Date().toISOString(),
    schoolCode: String(school.code ?? school.id),
    school,
    counts,
    collections,
  };
}

/** Every collection the panel knows how to read, for a "what is in here" note. */
export const KNOWN_COLLECTIONS: readonly string[] = SYNC_COLLECTIONS;
