/**
 * The panel's two own collections, and everything it writes to them.
 *
 * `kontaa_licences` is the registry of record for keys this panel has minted, and
 * `kontaa_admin_actions` is the audit trail. Both names are prefixed on purpose:
 * the production host already has a collection called `licences`, it is readable
 * by anonymous visitors, and its fields are not this panel's — so writing keys
 * there would publish them and fail anyway. A name the panel owns is created by
 * the panel, with rules that leave it superuser-only. Unlike the 14 collections
 * the app syncs, no client ever reads these.
 *
 * Creation is done through the live API rather than a `pb_migrations` file
 * because this repository ships no migrations directory: `pb_hooks/` is copied
 * onto the host, and a migration file left here would never be applied. README
 * carries the same schema as a pasteable fallback if the host forbids creating
 * collections over HTTP.
 */

import type PocketBase from "pocketbase";

import {
  ADMIN_ACTIONS_COLLECTION,
  LICENCES_COLLECTION,
  pocketbaseMessage,
  type UnknownRecord,
} from "./pocketbase";
import { parsePocketDate, text, toPocketDate } from "./records";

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

/** One field as PocketBase wants it, shared by create and by the repair path. */
function spec(field: FieldSpec) {
  return {
    type: field.type,
    name: field.name,
    ...(field.unique ? { unique: true } : {}),
    ...(field.onlyInt ? { onlyInt: true } : {}),
  };
}

function collectionPayload(name: string, fields: FieldSpec[]) {
  return {
    ...COLLECTION_BODY,
    name,
    fields: fields.map(spec),
  };
}

/**
 * Makes sure both collections are there and are the shape this file writes.
 *
 * The result is memoised per process: the check costs two round trips and every
 * page would otherwise pay it. A failure clears the memo, so a server that comes
 * back between requests does not stay broken for the container's lifetime.
 */
let ensuring: Promise<void> | null = null;

export function ensureCollections(pb: PocketBase): Promise<void> {
  ensuring ??= Promise.all([
    ensureOne(pb, LICENCES_COLLECTION, LICENCE_FIELDS),
    ensureOne(pb, ADMIN_ACTIONS_COLLECTION, ACTION_FIELDS),
  ])
    .then(() => undefined)
    .catch((error) => {
      ensuring = null;
      throw error;
    });
  return ensuring;
}

/** Drops the memo. Only a test needs this; a running panel has one server. */
export function resetCollectionsCache(): void {
  ensuring = null;
}

/**
 * One collection: created, adopted, or repaired.
 *
 * An existing name used to be enough, and that is how a minted key ended up in
 * the host's unrelated `licences` collection — rejected there, with no clue as to
 * why. So the panel now compares what it is about to write against what the server
 * actually has, and fixes the two ways that can differ: absent fields and rules that
 * let strangers read a licence registry.
 */
async function ensureOne(pb: PocketBase, name: string, fields: FieldSpec[]): Promise<void> {
  let meta: CollectionMeta;
  try {
    meta = (await pb.send(`/api/collections/${name}`, {})) as CollectionMeta;
  } catch (error) {
    if (statusOf(error) === 404) {
      await createCollection(pb, name, fields);
      return;
    }
    throw new Error(
      `The panel could not read its own "${name}" collection from PocketBase: ` +
        `${pocketbaseMessage(error)}.`,
    );
  }

  const present = new Set(fieldNamesOf(meta));
  const missing = fields.filter((field) => !present.has(field.name));
  const open = RULE_FIELDS.filter((rule) => meta[rule] !== null && meta[rule] !== undefined);
  if (!missing.length && !open.length) return;

  try {
    await pb.send(`/api/collections/${meta.id || name}`, {
      method: "PATCH",
      body: {
        // Echo the server's own fields so the replaced list only ever adds.
        fields: [...(Array.isArray(meta.fields) ? meta.fields : []), ...missing.map(spec)],
        ...Object.fromEntries(open.map((rule) => [rule, null])),
      },
    });
  } catch (error) {
    const wanted = missing.length
      ? `is missing ${missing.map((field) => `"${field.name}"`).join(", ")}`
      : "is readable by more than superusers";
    throw new Error(
      `The "${name}" collection ${wanted} and could not be repaired: ` +
        `${pocketbaseMessage(error)}. Fix it with the schema in admin/README.md — the fields the ` +
        "panel writes, and every access rule left blank.",
    );
  }
}

async function createCollection(pb: PocketBase, name: string, fields: FieldSpec[]): Promise<void> {
  try {
    await pb.send(`/api/collections`, { method: "POST", body: collectionPayload(name, fields) });
  } catch (error) {
    throw new Error(
      `The panel needs a "${name}" collection and could not create it: ` +
        `${pocketbaseMessage(error)}. Create it with the schema in admin/README.md, or give this ` +
        "account the right to create collections.",
    );
  }
}

/** The subset of a PocketBase collection record this panel reads. */
type CollectionMeta = {
  id: string;
  fields?: unknown[];
  listRule?: string | null;
  viewRule?: string | null;
  createRule?: string | null;
  updateRule?: string | null;
  deleteRule?: string | null;
};

const RULE_FIELDS = ["listRule", "viewRule", "createRule", "updateRule", "deleteRule"] as const;

function fieldNamesOf(meta: CollectionMeta): string[] {
  if (!Array.isArray(meta.fields)) return [];
  return meta.fields
    .map((field) => (field as { name?: unknown }).name)
    .filter((name): name is string => typeof name === "string");
}

function statusOf(error: unknown): number | undefined {
  return (error as { status?: number } | null | undefined)?.status;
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

/**
 * Writes a minted key to the registry and returns its record id.
 *
 * The body is spelled out field by field. `LicenceRow` is camelCase because that
 * is what the route and the signing code use, and PocketBase's fields are not:
 * spreading the row sent `licenceId` where the schema has `licence_id`, so every
 * unique, required-sounding column arrived empty and the server's answer was a
 * flat rejection.
 */
export async function recordLicence(
  pb: PocketBase,
  actor: string,
  row: LicenceRow,
): Promise<UnknownRecord> {
  await ensureCollections(pb);
  return pb.collection(LICENCES_COLLECTION).create({
    licence_id: row.licenceId,
    school_id: row.schoolId,
    school_name: row.schoolName,
    plan: row.plan,
    seats: row.seats,
    // A date field wants `YYYY-MM-DD HH:MM:SS`, and an empty one wants `""`,
    // not null — PocketBase rejects null on a non-optional date.
    issued_at: toPocketDate(row.issuedAt),
    expires_at: toPocketDate(row.expiresAt),
    duration_label: row.durationLabel,
    machine_id: row.machineId ?? "",
    issued_to: row.issuedTo,
    notes: row.notes,
    key: row.key,
    status: row.status,
    revoked_reason: row.revokedReason ?? "",
    created_by: actor,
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

/**
 * A page of a panel collection, newest first — and never a blank screen.
 *
 * A `sort` field PocketBase does not accept comes back as HTTP 400 carrying the
 * fixed sentence "Something went wrong while processing your request." and no
 * field detail whatsoever, and that is how the licence registry vanished: an
 * ordering nicety, refused by the server, took the whole page with it. So the
 * panel asks for the order it wants and, if the server will not give it, pays one
 * more request for an unordered page and sorts that here.
 */
async function listNewest(
  pb: PocketBase,
  name: string,
  page: number,
  perPage: number,
): Promise<UnknownRecord[]> {
  let items: UnknownRecord[];
  try {
    try {
      const list = await pb.collection(name).getList<UnknownRecord>(page, perPage, {
        sort: "-created",
      });
      items = list.items;
    } catch (error) {
      if (!sortRefused(error)) throw error;
      const list = await pb.collection(name).getList<UnknownRecord>(page, perPage);
      items = list.items;
    }
  } catch (error) {
    const refusal = pocketbaseMessage(error);
    throw new Error(
      `The panel could not read its "${name}" records: ${refusal}. ` +
        (refusal === UNPROCESSABLE
          ? "PocketBase answers that way when a `sort` or `filter` names a field the collection " +
            "does not have, so this collection is not the shape the panel expects. Delete it in " +
            "the dashboard and reload; the panel creates `kontaa_licences` and " +
            "`kontaa_admin_actions` for itself."
          : "admin/README.md lists the fields and access rules these collections need."),
    );
  }

  return newestFirst(items);
}

/**
 * PocketBase's answer to a query it cannot resolve, captured verbatim from the
 * production host (`?sort=-nosuchfield` on a collection you can read returns
 * exactly this, with `data` empty — no field named, no reason given).
 */
const UNPROCESSABLE = "Something went wrong while processing your request.";

/** Whether the server refused to order these rows, as opposed to failing. */
function sortRefused(error: unknown): boolean {
  return pocketbaseMessage(error) === UNPROCESSABLE;
}

/** Newest first by `created`; `id` breaks a tie because it is time-ordered too. */
function newestFirst(items: UnknownRecord[]): UnknownRecord[] {
  return [...items].sort((a, b) => {
    const at = parsePocketDate(text(a, "created"))?.getTime() ?? 0;
    const bt = parsePocketDate(text(b, "created"))?.getTime() ?? 0;
    return bt !== at ? bt - at : text(b, "id").localeCompare(text(a, "id"));
  });
}

export async function listLicences(pb: PocketBase): Promise<UnknownRecord[]> {
  await ensureCollections(pb);
  return listNewest(pb, LICENCES_COLLECTION, 1, 100);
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
  return listNewest(pb, ADMIN_ACTIONS_COLLECTION, 1, limit);
}
