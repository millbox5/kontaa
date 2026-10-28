import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import {
  LicenceInputError,
  removeLicenceDevice,
  schoolLicence,
  setSchoolLicence,
} from "@/lib/licence/activation";
import { LICENCE_PLANS } from "@/lib/licence/plans";
import { listPlans } from "@/lib/payments/server";
import { logAction } from "@/lib/registry";

const ACTIONS = ["activate", "deactivate", "removeDevice"] as const;
type Action = (typeof ACTIONS)[number];

/** Plans the panel accepts, including any custom plans on the licensing server. */
async function allowedPlans(): Promise<string[]> {
  const plans = new Set<string>(LICENCE_PLANS);
  if (!licenceServerConfigured()) return [...plans];
  try {
    const active = await listPlans();
    for (const plan of active) {
      if (plan.active && plan.code) plans.add(plan.code);
    }
  } catch {
    // The activation switch must keep working when billing is unreachable.
  }
  return [...plans];
}

/**
 * Turns a school's licence on or off, or frees a computer's seat.
 *
 * The panel owns the switch. A payment sets the same fields from the licensing
 * service, but an operator must be able to activate a school when mobile money
 * is not involved, or when a support call cannot wait for a webhook.
 */
export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const action = String(body.action ?? "") as Action;
    if (!ACTIONS.includes(action)) {
      throw new Forbidden(400, `Choose one of ${ACTIONS.join(", ")}.`);
    }

    const schoolId = String(body.schoolId ?? "").trim();
    if (!schoolId) throw new Forbidden(400, "Choose a school first.");
    const school = await pb.collection("schools").getOne(schoolId);
    const current = schoolLicence(school);
    const code = String(school.code ?? school.id);

    if (action === "removeDevice") {
      const deviceId = String(body.deviceId ?? "").trim();
      const device = await removeLicenceDevice(pb, { schoolId, deviceId });
      await logAction(pb, {
        actor,
        action: "licence.device.remove",
        target: deviceId,
        school: code,
        note: "Seat freed by an operator.",
      });
      return json({ ok: true, deviceId, status: "revoked", device });
    }

    const plans = await allowedPlans();
    const plan = String(body.plan ?? current.plan).trim().toLowerCase();
    const seats = body.seats === undefined ? current.seats : Number(body.seats);
    const updated = await setSchoolLicence(
      pb,
      {
        schoolId,
        active: action === "activate",
        seats,
        plan,
      },
      plans,
    );

    await logAction(pb, {
      actor,
      action: action === "activate" ? "licence.activate" : "licence.deactivate",
      target: schoolId,
      school: code,
      note:
        action === "activate"
          ? `Plan ${plan} · ${seats} seat${seats === 1 ? "" : "s"}`
          : `Stopped at the next check-in · ${seats} seat${seats === 1 ? "" : "s"} kept`,
    });

    return json({ ok: true, action, licence: schoolLicence(updated) });
  } catch (error) {
    if (error instanceof LicenceInputError) {
      return jsonError(new Forbidden(400, error.message));
    }
    return jsonError(error);
  }
}
