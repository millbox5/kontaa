import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { issueServerLicence } from "@/lib/licence/server";
import { LICENCE_PLANS, presetById, type LicencePlan } from "@/lib/licence/signer";

export async function POST(request: Request) {
  try {
    const { email } = requireAdminIdentity(request, true);
    if (!licenceServerConfigured()) {
      throw new Forbidden(503, "Configure LICENCE_SERVER_URL to the Python backend before issuing licences.");
    }

    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const plan = String(body.plan ?? "").trim();
    if (!LICENCE_PLANS.includes(plan as LicencePlan)) {
      throw new Forbidden(400, `Choose a plan: ${LICENCE_PLANS.join(", ")}.`);
    }
    const duration = String(body.duration ?? "1y");
    let preset: ReturnType<typeof presetById>;
    try {
      preset = presetById(duration);
    } catch {
      throw new Forbidden(400, "Choose a valid licence term.");
    }

    const durationSeconds =
      preset.seconds !== null && preset.seconds < 86_400 ? preset.seconds : null;
    const durationDays =
      preset.seconds === null ? null : Math.max(1, Math.round(preset.seconds / 86_400));
    const result = await issueServerLicence({
      schoolCode: String(body.schoolCode ?? "").trim(),
      schoolName: String(body.schoolName ?? "").trim() || String(body.schoolCode ?? "").trim(),
      plan: plan as LicencePlan,
      seats: Number(body.seats ?? 0),
      email: String(body.email ?? "").trim(),
      issuedTo: String(body.issuedTo ?? "").trim(),
      notes: String(body.notes ?? "").trim(),
      durationDays,
      durationSeconds,
      actor: email,
    });

    return json({
      key: null,
      codes: result.codes.map(({ code }) => code),
      server: true,
      payload: {
        licence_id: result.licence.licenceId,
        school_id: result.licence.schoolCode,
        school_name: result.licence.schoolName,
        plan: result.licence.plan,
        seats: result.licence.seats,
        issued_at: result.licence.issuedAt,
        expires_at: durationDays === null ? null : result.licence.expiresAt,
        duration_label: result.licence.durationLabel,
        issued_to: result.licence.issuedTo,
        notes: result.licence.notes,
      },
      id: result.licence.licenceId,
    });
  } catch (error) {
    return jsonError(error);
  }
}
