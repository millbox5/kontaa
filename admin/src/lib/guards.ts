/**
 * Guards two screens share, so neither can be bypassed by using the other.
 *
 * The Accounts page and the Records browser both reach the same user rows; a
 * rule that only lived on one page would be a hole on the other.
 */

import type PocketBase from "pocketbase";

import { Forbidden } from "./auth";
import { pbFilter } from "./pocketbase";
import { text } from "./records";

export interface AdminGuard {
  id: string;
  role: string;
  status: string;
  school: string;
  name: string;
}

/**
 * Refuses to take away a school's last way of administering itself.
 *
 * Without this, one careless click on the only admin account leaves a school
 * that no one can sign in to and no one can unlock — the app has no password
 * reset path that does not go through an admin. Applied to disable, removal and
 * permanent deletion alike: every one of them stops that person signing in.
 */
export async function refuseRemovingLastAdmin(
  pb: PocketBase,
  target: AdminGuard,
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

/** Builds the guard shape straight from a user record. */
export function guardFromUser(record: Record<string, unknown>): AdminGuard {
  return {
    id: String(record.id ?? ""),
    role: text(record, "role"),
    status: text(record, "status") || "active",
    school: text(record, "school"),
    name: text(record, "username", "email") || String(record.id ?? ""),
  };
}
