/**
 * Removing records without ever losing data by accident.
 *
 * PocketBase gives an operator two bad answers here: a hard delete of a row
 * another collection still points at fails with "Failed to delete record. Make
 * sure that the record is not part of a required relation reference", and the
 * only way to make that go away is `cascadeDelete`, which deletes the pointing
 * rows too — requisitions vanishing because an approver left is exactly the
 * production failure this panel must not be able to click.
 *
 * So the panel deletes in two modes, and neither is the raw PocketBase one:
 *
 * * **Remove** — a tombstone. `deleted_at` is stamped and the row stays exactly
 *   where it is: no relation is touched, no reference is cleared, nothing
 *   cascades, and the existing sync pull carries the removal to every device of
 *   the school, which is how the app's own deletes have always worked
 *   (`pb_hooks/sync.js` `pushOne`). It is reversible.
 * * **Delete permanently** — a hard delete, offered only when the dependency
 *   scan below finds no live record anywhere that still points at the row. The
 *   scan runs the query PocketBase should have run: every relation field across
 *   every collection, filtered on this record id, ignoring rows that are already
 *   tombstoned. If anything points, the purge is refused with the collection,
 *   the field, and a sample of the ids — not a fixed sentence.
 *
 * Collections that carry no `deleted_at` field (sessions, devices) have no
 * tombstone to stamp; there, permanent deletion is the only mode, and the same
 * scan still has to come back empty first. The migration
 * `pb_migrations/1761780000_record_tombstones.js` adds `deleted_at` to every
 * synced collection so Remove is available across the board.
 */

import type PocketBase from "pocketbase";

import { Forbidden } from "./auth";
import { SYNC_COLLECTIONS, type UnknownRecord } from "./pocketbase";
import { text } from "./records";

/** Every collection the Records screen can list and act on. */
export const DELETABLE_COLLECTIONS: readonly string[] = [
  ...SYNC_COLLECTIONS,
  "user_sessions",
];

/**
 * A relation field on one collection pointing at another.
 *
 * `collection` is the holder, `target` the pointed-at; both are names, because
 * every query this file runs is spelled with names.
 */
export interface RelationPointer {
  collection: string;
  field: string;
  target: string;
  required: boolean;
  cascadeDelete: boolean;
  maxSelect: number;
}

/** Live records pointing at the row about to be deleted. */
export interface Dependency {
  collection: string;
  field: string;
  /** Live row count, or -1 when the pointing collection could not be read. */
  count: number;
  /** Up to three record ids, enough for an operator to go look. */
  sample: string[];
}

/** What one collection contributes to the deletion picture. */
export interface CollectionMeta {
  id: string;
  name: string;
  hasDeletedAt: boolean;
  /** Every field name, so screens can ask "does this collection have a school?" without a second round trip. */
  fields: string[];
  /** Relation fields on other collections that point at this one. */
  pointers: RelationPointer[];
}

interface RawField {
  type?: unknown;
  name?: unknown;
  required?: unknown;
  cascadeDelete?: unknown;
  maxSelect?: unknown;
  collectionId?: unknown;
}

/**
 * Reads every collection once and reduces it to what deletion needs: does this
 * collection hold a tombstone, and which fields anywhere point at it.
 *
 * Relation fields store their target as `collectionId`, so the id→name map is
 * built before the fields are walked. A collection the panel has never heard of
 * is still scanned — production has been known to gain a collection nobody
 * committed.
 */
export async function loadCollectionMetas(pb: PocketBase): Promise<CollectionMeta[]> {
  const page = (await pb.send("/api/collections?perPage=300", {})) as {
    items?: Record<string, unknown>[];
  };
  const items = page.items ?? [];
  const names = new Map<string, string>();
  for (const item of items) names.set(String(item.id ?? ""), String(item.name ?? ""));

  const metas: CollectionMeta[] = items.map((item) => {
    const fields = fieldsOf(item);
    const holder = String(item.name ?? "");
    const pointers: RelationPointer[] = [];
    for (const field of fields) {
      if (field.type !== "relation" || typeof field.name !== "string") continue;
      const target = names.get(String(field.collectionId ?? ""));
      if (!target) continue;
      const maxSelect = Number(field.maxSelect ?? 1);
      pointers.push({
        collection: holder,
        field: field.name,
        target,
        required: field.required === true,
        cascadeDelete: field.cascadeDelete === true,
        // 0 means "no limit" — still multi, so it keeps its own value here and
        // `dependencyFilter` decides the match form.
        maxSelect: Number.isFinite(maxSelect) && maxSelect >= 0 ? maxSelect : 1,
      });
    }
    return {
      id: String(item.id ?? holder),
      name: holder,
      hasDeletedAt: fields.some((field) => field.name === "deleted_at" && field.type === "text"),
      fields: fields
        .map((field) => (typeof field.name === "string" ? field.name : ""))
        .filter(Boolean),
      pointers,
    };
  });
  return metas;
}

function fieldsOf(item: Record<string, unknown>): RawField[] {
  return Array.isArray(item.fields) ? (item.fields as RawField[]) : [];
}

/**
 * The filter that finds rows of the holder still pointing at `recordId`.
 *
 * Tombstoned holders exclude their own removed rows — a soft-deleted requisition
 * must not block purging the item it once named. A multi-relation stores a JSON
 * array, where `~` is the contains that also matches a lone id string.
 */
export function dependencyFilter(
  pointer: RelationPointer,
  recordId: string,
  holderTombstoned: boolean,
): string {
  const escape = recordId.replace(/\\/g, "\\\\").replace(/'/g, "\\'");
  // Single relations store one id; anything else (maxSelect > 1, or 0 = no
  // limit) stores a JSON array, where `~` is the contains that also matches a
  // lone id string.
  const match =
    pointer.maxSelect === 1
      ? `${pointer.field} = '${escape}'`
      : `${pointer.field} ~ '${escape}'`;
  return holderTombstoned ? `${match} && deleted_at = ''` : match;
}

/**
 * Every live record that still points at this row.
 *
 * A refused query is not a pass: an unreadable pointer is reported with
 * `count = -1`, which keeps a purge from quietly succeeding on top of rows the
 * scan could not check.
 */
export async function findDependencies(
  pb: PocketBase,
  metas: CollectionMeta[],
  collection: string,
  recordId: string,
): Promise<Dependency[]> {
  const own = metas.find((meta) => meta.name === collection);
  if (!own) throw new Forbidden(404, `PocketBase has no collection "${collection}".`);
  const tombstoned = new Map(metas.map((meta) => [meta.name, meta.hasDeletedAt]));

  const found: Dependency[] = [];
  for (const meta of metas) {
    for (const pointer of meta.pointers) {
      if (pointer.target !== own.name) continue;
      try {
        const page = await pb
          .collection(pointer.collection)
          .getList<UnknownRecord>(1, 3, {
            filter: dependencyFilter(pointer, recordId, tombstoned.get(meta.name) ?? false),
            fields: "id",
          });
        if (page.totalItems > 0) {
          found.push({
            collection: pointer.collection,
            field: pointer.field,
            count: page.totalItems,
            sample: page.items.map((row) => row.id),
          });
        }
      } catch {
        found.push({ collection: pointer.collection, field: pointer.field, count: -1, sample: [] });
      }
    }
  }
  return found;
}

/** A sentence naming what blocks the delete, with ids to go look at. */
export function dependencyMessage(label: string, deps: Dependency[]): string {
  const parts = deps.map((dep) => {
    const where = `${dep.collection}.${dep.field}`;
    if (dep.count < 0) return `${where} (could not be read — fix it before deleting)`;
    return `${dep.count} row${dep.count === 1 ? "" : "s"} in ${where} [${dep.sample.join(", ")}${
      dep.count > dep.sample.length ? ", …" : ""
    }]`;
  });
  return (
    `"${label}" cannot be deleted permanently: ${parts.join("; ")} still point at it. ` +
    "Delete those records first, or Remove this one instead — a tombstone keeps " +
    "every relation intact and is reversible."
  );
}

/** The identifier a purge confirmation must be typed against. */
export function recordLabel(record: UnknownRecord): string {
  return (
    text(record, "code", "username", "name", "device_label", "install_id", "client_id") ||
    String(record.id ?? "")
  );
}

export function isRemoved(record: Record<string, unknown>): boolean {
  return Boolean(text(record, "deleted_at"));
}

/** `YYYY-MM-DD HH:MM:SS` — the format every `deleted_at` here is a text field in. */
export function tombstoneNow(): string {
  return new Date().toISOString().replace("T", " ").slice(0, 19);
}

/**
 * Stamps the tombstone.
 *
 * Users also get `status`/`is_active` set, exactly as `pushOne` does on a
 * client-side delete (`pb_hooks/sync.js`): `requireActiveUser` honours the
 * status, and a tombstoned-but-active account would otherwise keep syncing.
 */
export async function softRemove(
  pb: PocketBase,
  metas: CollectionMeta[],
  collection: string,
  id: string,
): Promise<UnknownRecord> {
  requireTombstone(metas, collection);
  const payload: Record<string, unknown> = { deleted_at: tombstoneNow() };
  if (collection === "users") {
    payload.status = "suspended";
    payload.is_active = false;
  }
  return pb.collection(collection).update(id, payload) as Promise<UnknownRecord>;
}

/**
 * Clears the tombstone.
 *
 * For users this also re-enables: the status a removal overwrote is not stored
 * anywhere, and an operator who restores an account means it to sign in again.
 */
export async function restore(
  pb: PocketBase,
  metas: CollectionMeta[],
  collection: string,
  id: string,
): Promise<UnknownRecord> {
  requireTombstone(metas, collection);
  const payload: Record<string, unknown> = { deleted_at: "" };
  if (collection === "users") {
    payload.status = "active";
    payload.is_active = true;
  }
  return pb.collection(collection).update(id, payload) as Promise<UnknownRecord>;
}

/**
 * The hard delete, gated on an empty dependency scan.
 *
 * This is the only path in the panel that calls `delete()`, and it never runs
 * on a row anything still points at — the scan has already answered the
 * question PocketBase answers with an opaque 400.
 */
export async function purge(
  pb: PocketBase,
  metas: CollectionMeta[],
  collection: string,
  id: string,
  label: string,
): Promise<void> {
  const deps = await findDependencies(pb, metas, collection, id);
  if (deps.length) throw new Forbidden(409, dependencyMessage(label, deps));
  await pb.collection(collection).delete(id);
}

function requireTombstone(metas: CollectionMeta[], collection: string): void {
  const meta = metas.find((item) => item.name === collection);
  if (!meta) throw new Forbidden(404, `PocketBase has no collection "${collection}".`);
  if (!meta.hasDeletedAt) {
    throw new Forbidden(
      400,
      `"${collection}" has no deleted_at field, so it cannot carry a tombstone. ` +
        "Apply pb_migrations/1761780000_record_tombstones.js on the PocketBase host, " +
        "or use Delete permanently — it is refused while any record still points at the row.",
    );
  }
}
