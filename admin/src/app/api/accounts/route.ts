/**
 * Disables or re-enables one account.
 *
 * Removing and permanently deleting accounts do not live here — they are the
 * `remove`/`purge` actions of `/api/records`, shared with the Records screen so
 * both paths get the same tombstone, the same dependency scan, and the same
 * last-admin guard. This route keeps only the two settings that are account
 * state rather than record existence:
 *
 * Disabling is the everyday answer and reversible. `requireActiveUser`
 * (`pb_hooks/sync.js:69`) refuses anybody whose `status` is not `active`, so
 * the account's very next sync call is refused. It does not stop a request
 * already in flight carrying a token minted earlier: PocketBase tokens are
 * signed, not looked up, so one stays cryptographically valid until it expires.
 * Ending a session on the spot is what Remove (the tombstone, which also sets
 * `status: suspended`) plus expiry does.
 */

import { Forbidden, json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import { guardFromUser, refuseRemovingLastAdmin } from "@/lib/guards";
import { text } from "@/lib/records";
import { logAction } from "@/lib/registry";

const ACTIONS = ["disable", "enable"] as const;
type Action = (typeof ACTIONS)[number];

export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const id = String(body.id ?? "").trim();
    const action = String(body.action ?? "") as Action;
    if (!id) throw new Forbidden(400, "No account was named.");
    if (!ACTIONS.includes(action)) {
      throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    }

    const user = await pb.collection("users").getOne(id);
    const name = text(user, "username", "email", "full_name");
    if (!name) throw new Forbidden(400, "That record has no username to confirm against.");
    requireConfirmation(body, name);

    if (action === "disable") {
      await refuseRemovingLastAdmin(pb, guardFromUser(user));
    }

    // `is_active` is what the app's own model calls the flag; `status` is what
    // the hooks read. Both are set so a future reader of either agrees. A field
    // the collection does not define is ignored by PocketBase, not an error.
    await pb.collection("users").update(id, {
      status: action === "disable" ? "suspended" : "active",
      is_active: action === "disable" ? false : true,
    });

    await logAction(pb, {
      actor,
      action: `account.${action}`,
      target: name,
      school: text(user, "school_code") || text(user, "school"),
      note: String(body.note ?? "").trim(),
    });

    return json({ ok: true, id, action });
  } catch (error) {
    return jsonError(error);
  }
}
