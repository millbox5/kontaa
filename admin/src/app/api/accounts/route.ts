import type PocketBase from "pocketbase";

import { Forbidden, json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import { pbFilter } from "@/lib/pocketbase";
import { text } from "@/lib/records";
import { logAction } from "@/lib/registry";

const ACTIONS = ["disable", "enable", "delete"] as const;
type Action = (typeof ACTIONS)[number];

/**
 * Disables, re-enables, or deletes one account.
 *
 * ## Why disable and delete are different answers
 *
 * `requireActiveUser` (`pb_hooks/sync.js:69`) refuses anybody whose `status` is
 * not `active`, so disabling stops that person's sync and hook access on their
 * very next call. It does not stop a request already in flight carrying a token
 * minted earlier: PocketBase tokens are signed, not looked up, so one stays
 * cryptographically valid until it expires. Deleting the record is what kills a
 * session, because the token then has no record to resolve to.
 *
 * Disabling is the everyday answer and reversible. Delete is for an account that
 * must not come back, and the UI asks for the username typed out before it acts.
 */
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

    const status = text(user, "status") || "active";
    const school = text(user, "school");
    const role = text(user, "role");

    if (action !== "enable") {
      await refuseLastAdmin(pb, { id, name, role, status, school });
    }

    if (action === "delete") {
      await pb.collection("users").delete(id);
    } else {
      // `is_active` is what the app's own model calls the flag; `status` is what
      // the hooks read. Both are set so a future reader of either agrees. A field
      // the collection does not define is ignored by PocketBase, not an error.
      await pb.collection("users").update(id, {
        status: action === "disable" ? "suspended" : "active",
        is_active: action === "disable" ? false : true,
      });
    }

    await logAction(pb, {
      actor,
      action: `account.${action}`,
      target: name,
      school: text(user, "school_code") || school,
      note: String(body.note ?? "").trim(),
    });

    return json({ ok: true, id, action });
  } catch (error) {
    return jsonError(error);
  }
}

/**
 * Refuses to take away a school's last way of administering itself.
 *
 * Without this, one careless click on the only admin account leaves a school
 * that no one can sign in to and no one can unlock — the app has no password
 * reset path that does not go through an admin.
 */
async function refuseLastAdmin(
  pb: PocketBase,
  target: { id: string; name: string; role: string; status: string; school: string },
): Promise<void> {
  if (target.role !== "admin" || target.status !== "active" || !target.school) return;

  const remaining = await pb.collection("users").getList(1, 2, {
    filter: [
      pbFilter("school", target.school),
      pbFilter("role", "admin"),
      pbFilter("status", "active"),
    ].join(" && "),
  });

  const others = remaining.items.filter((row) => row.id !== target.id);
  if (others.length === 0) {
    throw new Forbidden(
      409,
      `${target.name} is the only active admin left for this school. Make another ` +
        "account an admin in the app first, then come back.",
    );
  }
}
