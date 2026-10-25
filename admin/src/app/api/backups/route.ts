import { Forbidden, json, jsonError, requireAdmin, requireConfirmation } from "@/lib/auth";
import { assertSafeKey, createBackup, deleteBackup, restoreBackup } from "@/lib/backups";
import { logAction } from "@/lib/registry";

const ACTIONS = ["create", "restore", "delete"] as const;

/**
 * Whole-instance backups: create, restore, delete.
 *
 * These act on every school at once, and a restore replaces the live database.
 * That is why restore and delete both demand the file name typed in, and why the
 * page that calls this says plainly what a restore does instead of burying it in
 * a tooltip.
 */
export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const action = String(body.action ?? "") as (typeof ACTIONS)[number];
    if (!ACTIONS.includes(action)) {
      throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    }

    if (action === "create") {
      const key = await createBackup(pb, String(body.name ?? ""));
      await logAction(pb, { actor, action: "backup.create", target: key });
      return json({ ok: true, action, key });
    }

    const key = assertSafeKey(String(body.key ?? ""));
    requireConfirmation(body, key);

    if (action === "restore") {
      await restoreBackup(pb, key);
    } else {
      await deleteBackup(pb, key);
    }
    await logAction(pb, {
      actor,
      action: `backup.${action}`,
      target: key,
      note: String(body.note ?? "").trim(),
    });
    return json({ ok: true, action, key });
  } catch (error) {
    return jsonError(error);
  }
}
