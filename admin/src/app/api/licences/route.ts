import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceSigningKey } from "@/lib/env";
import { LICENCE_PLANS, issueLicence, type LicencePlan } from "@/lib/licence/signer";
import { logAction, recordLicence } from "@/lib/registry";

/**
 * Mints a licence key and writes it to the registry.
 *
 * Both halves happen here on purpose. A key that was never recorded is a key
 * nobody can explain later — not to a school asking when their term ends, and
 * not to the next operator wondering why writes stopped.
 */
export async function POST(request: Request) {
  try {
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const plan = String(body.plan ?? "").trim();
    if (!LICENCE_PLANS.includes(plan as LicencePlan)) {
      throw new Forbidden(400, `Choose a plan: ${LICENCE_PLANS.join(", ")}.`);
    }

    const { key, payload } = issueLicence(
      {
        schoolCode: String(body.schoolCode ?? ""),
        schoolName: String(body.schoolName ?? ""),
        plan: plan as LicencePlan,
        seats: Number(body.seats ?? 0),
        duration: String(body.duration ?? ""),
        issuedTo: String(body.issuedTo ?? ""),
        notes: String(body.notes ?? ""),
        machineId: String(body.machineId ?? ""),
        licenceId: String(body.licenceId ?? ""),
      },
      await licenceSigningKey(),
    );

    const record = await recordLicence(pb, email, {
      licenceId: payload.licence_id,
      schoolId: payload.school_id,
      schoolName: payload.school_name,
      plan: payload.plan,
      seats: payload.seats,
      issuedAt: payload.issued_at,
      expiresAt: payload.expires_at,
      durationLabel: payload.duration_label,
      machineId: payload.machine_id,
      issuedTo: payload.issued_to,
      notes: payload.notes,
      key,
      status: "active",
      revokedReason: "",
    });

    await logAction(pb, {
      actor: email,
      action: "licence.issue",
      target: payload.licence_id,
      school: payload.school_id,
      note: `${payload.plan} · ${payload.seats} seats · ${payload.duration_label}`,
    });

    return json({ key, payload, id: record.id });
  } catch (error) {
    return jsonError(error);
  }
}
