/**
 * Remove, restore, or permanently delete one record in any synced collection.
 *
 * Three actions, deliberately unequal:
 *
 * * `remove` stamps `deleted_at` (plus the user flags the sync hooks honour)
 *   and touches nothing else. It is the everyday answer, reversible, and it
 *   cannot produce a relation error because the row is never removed.
 * * `restore` clears the tombstone.
 * * `purge` is the only hard delete. It demands the record's own identifier
 *   typed in, and it refuses when any live record still points at the row —
 *   with the collection, field and sample ids, instead of PocketBase's fixed
 *   "required relation reference" sentence.
 *
 * Everything is audited to `kontaa_admin_actions` like every other mutation.
 */

import { Forbidden, json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import {
  DELETABLE_COLLECTIONS,
  loadCollectionMetas,
  purge,
  recordLabel,
  restore,
  softRemove,
} from "@/lib/deletions";
import { guardFromUser, refuseRemovingLastAdmin } from "@/lib/guards";
import { pocketbaseMessage, type UnknownRecord } from "@/lib/pocketbase";
import { text } from "@/lib/records";
import { logAction } from "@/lib/registry";

const ACTIONS = ["remove", "restore", "purge"] as const;
type Action = (typeof ACTIONS)[number];

function statusOf(error: unknown): number | undefined {
  return (error as { status?: number } | null | undefined)?.status;
}

export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const collection = String(body.collection ?? "").trim();
    const id = String(body.id ?? "").trim();
    const action = String(body.action ?? "") as Action;

    if (!DELETABLE_COLLECTIONS.includes(collection as (typeof DELETABLE_COLLECTIONS)[number])) {
      throw new Forbidden(400, `"${collection}" is not a collection this panel removes records from.`);
    }
    if (!id) throw new Forbidden(400, "No record was named.");
    if (!ACTIONS.includes(action)) {
      throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    }

    let record: UnknownRecord;
    try {
      record = await pb.collection(collection).getOne<UnknownRecord>(id);
    } catch (error) {
      if (statusOf(error) === 404) {
        throw new Forbidden(404, "That record is not there any more — someone got to it first.");
      }
      throw error;
    }
    const label = recordLabel(record);

    if (collection === "users" && action !== "restore") {
      await refuseRemovingLastAdmin(pb, guardFromUser(record));
    }

    const metas = await loadCollectionMetas(pb);
    const note = String(body.note ?? "").trim();

    if (action === "purge") {
      requireConfirmation(body, label);
      try {
        await purge(pb, metas, collection, id, label);
      } catch (error) {
        if (error instanceof Forbidden) throw error;
        throw new Error(pocketbaseMessage(error, `Deleting "${label}" failed.`));
      }
    } else if (action === "remove") {
      await softRemove(pb, metas, collection, id);
    } else {
      await restore(pb, metas, collection, id);
    }

    await logAction(pb, {
      actor,
      action: `record.${action}`,
      target: `${collection}:${label}`,
      school: text(record, "school_code") || "",
      note,
    });

    return json({ ok: true, id, action, collection });
  } catch (error) {
    return jsonError(error);
  }
}
