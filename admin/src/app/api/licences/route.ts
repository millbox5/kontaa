import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured, licenceSigningKey } from "@/lib/env";
import { issueServerLicence } from "@/lib/licence/server";
import {
  LICENCE_PLANS,
  issueLicence,
  presetById,
  type LicencePlan,
} from "@/lib/licence/signer";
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

    const licenceRequest = {
      schoolCode: String(body.schoolCode ?? ""),
      schoolName: String(body.schoolName ?? ""),
      plan: plan as LicencePlan,
      seats: Number(body.seats ?? 0),
      duration: String(body.duration ?? "1y"),
      email: String(body.email ?? "").trim(),
      issuedTo: String(body.issuedTo ?? ""),
      notes: String(body.notes ?? ""),
      machineId: String(body.machineId ?? ""),
      licenceId: String(body.licenceId ?? ""),
    };

    if (licenceServerConfigured()) {
      const preset = presetById(licenceRequest.duration);
      // Anything under a day travels as seconds so a demo term is not rounded
      // up to a full day; longer terms keep the day field the backend has
      // always accepted.
      const durationSeconds =
        preset.seconds !== null && preset.seconds < 86_400
          ? preset.seconds
          : null;
      const durationDays =
        preset.seconds === null
          ? null
          : Math.max(1, Math.round(preset.seconds / 86_400));
      const result = await issueServerLicence({
        schoolCode: licenceRequest.schoolCode,
        schoolName: licenceRequest.schoolName || licenceRequest.schoolCode,
        plan: licenceRequest.plan,
        seats: licenceRequest.seats,
        email: licenceRequest.email,
        issuedTo: licenceRequest.issuedTo,
        notes: licenceRequest.notes,
        durationDays,
        durationSeconds,
        actor: email,
      });

      await logAction(pb, {
        actor: email,
        action: "licence.issue",
        target: result.licence.licenceId,
        school: result.licence.schoolCode,
        note: `${result.licence.plan} · ${result.licence.seats} seats · ${result.licence.durationLabel}`,
      });

      return json({
        key: null,
        codes: result.codes.map((code) => code.code),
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
          machine_id: null,
          issued_to: result.licence.issuedTo,
          notes: result.licence.notes,
        },
        id: result.licence.licenceId,
      });
    }

    const { key, payload } = issueLicence(licenceRequest, await licenceSigningKey());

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
