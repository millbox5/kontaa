import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { setSchoolAccess, setUserAccess } from "@/lib/access/server";
import { licenceServerConfigured } from "@/lib/env";

const ACTIONS = ["pause-school", "resume-school", "deactivate-user", "activate-user"] as const;
type Action = (typeof ACTIONS)[number];

/** Pauses or resumes a school, or deactivates or reactivates one account. */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The Kontaa server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const action = String(body.action ?? "") as Action;
    if (!ACTIONS.includes(action)) throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    const target = String(body.target ?? "").trim();
    if (!target || target.length > 64) throw new Forbidden(400, "Choose a school or an account first.");

    const school = action === "pause-school" || action === "resume-school";
    const active = action === "resume-school" || action === "activate-user";
    if (school) await setSchoolAccess(target, active, email);
    else await setUserAccess(target, active, email);

    return json({ ok: true, action, target, active });
  } catch (error) {
    return jsonError(error);
  }
}
