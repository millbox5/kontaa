/**
 * The panel's two own collections, and everything it writes to them.
 *
 * `licences` is the registry of record for keys this panel has minted, and
 * `admin_actions` is the audit trail. Neither exists on the PocketBase today, so
 * the panel creates them on first use with rules that leave them superuser-only
 * — unlike the 14 collections the app syncs, no client ever reads these.
 *
 * Creation is done through the live API rather than a `pb_migrations` file
 * because this repository ships no migrations directory: `pb_hooks/` is copied
 * onto the host, and a migration file left here would never be applied. README
 * carries the same schema as a pasteable fallback if the host forbids creating
 * collections over HTTP.
 */

import type PocketBase from "pocketbase";

import { ADMIN_ACTIONS_COLLECTION, LICENCES_COLLECTION, type UnknownRecord } from "./pocketbase";
import { toPocketDate } from "./records";

/** Field types as PocketBase 0.26 names them, with only what matters set. */
type FieldSpec = {
  name: string;
  type: "text" | "number" | "date" | "json";
  unique?: boolean;
  onlyInt?: boolean;
};

const LICENCE_FIELDS: FieldSpec[] = [
  { name: "licence_id", type: "text", unique: true },
  { name: "school_id", type: "text" },
  { name: "school_name", type: "text" },
  { name: "plan", type: "text" },
  { name: "seats", type: "number", onlyInt: true },
  { name: "issued_at", type: "date" },
  { name: "expires_at", type: "date" },
  { name: "duration_label", type: "text" },
  { name: "machine_id", type: "text" },
  { name: "issued_to", type: "text" },
  { name: "notes", type: "text" },
  { name: "key", type: "text" },
  { name: "status", type: "text" },
  { name: "revoked_reason", type: "text" },
  { name: "created_by", type: "text" },
];

const ACTION_FIELDS: FieldSpec[] = [
  { name: "actor", type: "text" },
  { name: "action", type: "text" },
  { name: "target", type: "text" },
  { name: "school", type: "text" },
  { name: "note", type: "text" },
];

/**
 * No list/view rules at all. A record without rules is reachable by superusers
 * only, which is exactly right for a licence registry and an audit trail.
 */
const COLLECTION_BODY = {
  type: "base",
  listRule: null,
  viewRule: null,
  createRule: null,
  updateRule: null,
  deleteRule: null,
};

function collectionPayload(name: string, fields: FieldSpec[]) {
  return {
    ...COLLECTION_BODY,
    name,
    fields: fields.map((field) => ({
      type: field.type,
      name: field.name,
      ...(field.unique ? { unique: true } : {}),
      ...(field.onlyInt ? { onlyInt: true } : {}),
    })),
  };
}

/**
 * Creates both collections if the server does not have them.
 *
 * The result is memoised per process: the check costs two round trips and every
 * page would otherwise pay it. A failure clears the memo, so a server that comes
 * back between requests does not stay broken for the container's lifetime.
 */
let ensuring: Promise<void> | null = null;

export function ensureCollections(pb: PocketBase): Promise<void> {
  ensuring ??= createMissing(pb).catch((error) => {
    ensuring = null;
    throw error;
  });
  return ensuring;
}

async function createMissing(pb: PocketBase): Promise<void> {
  for (const [name, fields] of [
    [LICENCES_COLLECTION, LICENCE_FIELDS],
    [ADMIN_ACTIONS_COLLECTION, ACTION_FIELDS],
  ] as const) {
    if (await exists(pb, name)) continue;
    try {
      await pb.send(`/api/collections`, { method: "POST", body: collectionPayload(name, fields) });
    } catch (error) {
      throw new Error(
        `The panel needs a "${name}" collection and could not create it: ${
          error instanceof Error ? error.message : String(error)
        }. Create it with the schema in admin/README.md, or give this account the ` +
          "right to create collections.",
      );
    }
  }
}

async function exists(pb: PocketBase, name: string): Promise<boolean> {
  try {
    await pb.send(`/api/collections/${name}`, {});
    return true;
  } catch (error) {
    if ((error as { status?: number }).status === 404) return false;
    throw error;
  }
}

export interface LicenceRow {
  licenceId: string;
  schoolId: string;
  schoolName: string;
  plan: string;
  seats: number;
  issuedAt: string;
  expiresAt: string | null;
  durationLabel: string;
  machineId: string | null;
  issuedTo: string;
  notes: string;
  key: string;
  status: "active" | "revoked";
  revokedReason: string;
}

/** Writes a minted key to the registry and returns its record id. */
export async function recordLicence(
  pb: PocketBase,
  actor: string,
  row: LicenceRow,
): Promise<UnknownRecord> {
  await ensureCollections(pb);
  return pb.collection(LICENCES_COLLECTION).create({
    ...row,
    // A date field wants `YYYY-MM-DD HH:MM:SS`, and an empty one wants `""`,
    // not null — PocketBase rejects null on a non-optional date.
    issued_at: toPocketDate(row.issuedAt),
    expires_at: toPocketDate(row.expiresAt),
    created_by: actor,
    revoked_reason: row.revokedReason ?? "",
    machine_id: row.machineId ?? "",
  });
}

/** Marks a key revoked and remembers why. */
export async function revokeLicence(
  pb: PocketBase,
  id: string,
  reason: string,
): Promise<UnknownRecord> {
  await ensureCollections(pb);
  return pb.collection(LICENCES_COLLECTION).update(id, {
    status: "revoked",
    revoked_reason: reason,
  });
}

export async function listLicences(pb: PocketBase): Promise<UnknownRecord[]> {
  await ensureCollections(pb);
  const list = await pb.collection(LICENCES_COLLECTION).getList<UnknownRecord>(1, 100, {
    sort: "-created",
  });
  return list.items;
}

export interface ActionEntry {
  actor: string;
  action: string;
  target: string;
  school?: string;
  note?: string;
}

/**
 * Appends one audit row.
 *
 * Callers await this on purpose: an action that succeeded but was not recorded
 * is the failure mode an operator cannot reconstruct afterwards.
 */
export async function logAction(pb: PocketBase, entry: ActionEntry): Promise<void> {
  await ensureCollections(pb);
  await pb.collection(ADMIN_ACTIONS_COLLECTION).create({
    actor: entry.actor,
    action: entry.action,
    target: entry.target,
    school: entry.school ?? "",
    note: entry.note ?? "",
  });
}

/** The last pages of the audit trail, newest first. */
export async function recentActions(
  pb: PocketBase,
  limit = 20,
): Promise<UnknownRecord[]> {
  await ensureCollections(pb);
  const list = await pb.collection(ADMIN_ACTIONS_COLLECTION).getList<UnknownRecord>(1, limit, {
    sort: "-created",
  });
  return list.items;
}
