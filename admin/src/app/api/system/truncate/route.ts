import { json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import { logAction } from "@/lib/registry";
import { truncatePocketBase, truncateServer } from "@/lib/system";
import { TRUNCATE_CONFIRMATION } from "@/lib/system-shared";

/**
 * Empties both stores so a new deployment starts without test schools.
 *
 * The licensing server goes first: when it is unreachable or the token is wrong,
 * nothing has been removed yet and the operator gets that error instead of half
 * a reset. PocketBase then goes collection by collection, ending with the audit
 * trail, which is immediately given one row describing the wipe.
 */
export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    requireConfirmation(body, TRUNCATE_CONFIRMATION);
    const note = String(body.note ?? "").trim();

    const server = await truncateServer(actor, note);
    const collections = await truncatePocketBase(pb);

    await logAction(pb, {
      actor,
      action: "system.truncate",
      target: "all system data",
      note,
    });

    return json({ ok: true, collections, server });
  } catch (error) {
    return jsonError(error);
  }
}
