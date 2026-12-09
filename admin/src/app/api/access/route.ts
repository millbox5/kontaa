import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { setSchoolAccess, setUserAccess } from "@/lib/access/server";
import { licenceServerConfigured } from "@/lib/env";
import { logAction } from "@/lib/registry";

const ACTIONS = ["pause-school", "resume-school", "deactivate-user", "activate-user"] as const;
type Action = (typeof ACTIONS)[number];

/** Pauses or resumes a school, or deactivates or reactivates one account. */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The Kontaa server is not configured on this panel.");
    }
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const action = String(body.action ?? "") as Action;
    if (!ACTIONS.includes(action)) throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    const target = String(body.target ?? "").trim();
    if (!target || target.length > 64) throw new Forbidden(400, "Choose a school or an account first.");

    const school = action === "pause-school" || action === "resume-school";
    const active = action === "resume-school" || action === "activate-user";
    if (school) await setSchoolAccess(target, active, email);
    else await setUserAccess(target, active, email);

    // The panel's own activity log; a failure here must not undo the switch.
    await logAction(pb, {
      actor: email,
      action: school ? `school.${active ? "resume" : "pause"}` : `account.${active ? "activate" : "deactivate"}`,
      target: String(body.label ?? target).slice(0, 200),
      school: school ? target : String(body.school ?? "").slice(0, 64),
      note: active ? "Access restored." : "Access blocked; the app locks on its next check.",
    }).catch(() => undefined);

    return json({ ok: true, action, target, active });
  } catch (error) {
    return jsonError(error);
  }
}
