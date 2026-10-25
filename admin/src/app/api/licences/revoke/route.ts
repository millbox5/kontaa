import { Forbidden, json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import { LICENCES_COLLECTION } from "@/lib/pocketbase";
import { text } from "@/lib/records";
import { logAction, revokeLicence } from "@/lib/registry";

/**
 * Marks a key revoked and says why.
 *
 * This is bookkeeping, not enforcement: the app checks its own clock and the
 * signature, and a school that is offline cannot be reached. The registry exists
 * so support can tell the next person what happened — which is also why the
 * reason is required and shown in the table.
 */
export async function POST(request: Request) {
  try {
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const id = String(body.id ?? "").trim();
    if (!id) throw new Forbidden(400, "No licence was named.");
    const reason = String(body.reason ?? "").trim();
    if (reason.length < 3) {
      throw new Forbidden(400, "Say why, in a few words. That note is all a future reader gets.");
    }

    const record = await pb.collection(LICENCES_COLLECTION).getOne(id);
    requireConfirmation(body, text(record, "licence_id"));

    const updated = await revokeLicence(pb, id, reason);

    await logAction(pb, {
      actor: email,
      action: "licence.revoke",
      target: text(record, "licence_id"),
      school: text(record, "school_id"),
      note: reason,
    });

    return json({ ok: true, id: updated.id });
  } catch (error) {
    return jsonError(error);
  }
}
