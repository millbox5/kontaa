import {
  Forbidden,
  json,
  jsonError,
  requireAdminIdentity,
  requireConfirmation,
} from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { serverLicenceAction } from "@/lib/licence/server";

/**
 * Proxy one operator action to the licensing authority.
 *
 * The panel's own session and CSRF check gate this route; the shared admin
 * token gates the hop to the Python service. No code or token is returned here
 * except a freshly reissued activation code, which the UI shows once.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "Server licensing is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const action = String(body.action ?? "").trim();
    const licenceId = String(body.licenceId ?? "").trim();
    if (!action || !licenceId) {
      throw new Forbidden(400, "The action or licence was not named.");
    }

    if (action === "revoke") {
      requireConfirmation(body, licenceId);
    }

    const reason = String(body.reason ?? "").trim();
    if (["revoke", "suspend", "revokeDevice"].includes(action) && reason.length < 3) {
      throw new Forbidden(400, "Say why, in a few words.");
    }

    // Days are added on the licensing server to what the licence has left, so
    // renewing early never throws away the remaining time.
    let days: number | undefined;
    if (action === "extend") {
      days = Number(body.days ?? 0);
      if (!Number.isInteger(days) || days < 1 || days > 36500) {
        throw new Forbidden(400, "Give a whole number of days between 1 and 36500.");
      }
    }
    let seats: number | undefined;
    if (action === "seats") {
      seats = Number(body.seats ?? 0);
      if (!Number.isInteger(seats) || seats < 1 || seats > 500) {
        throw new Forbidden(400, "Give a whole number of seats between 1 and 500.");
      }
    }

    const result = await serverLicenceAction(
      action,
      licenceId,
      {
        reason,
        deviceId: body.deviceId,
        codeId: body.codeId,
        days,
        seats,
      },
      email,
    );
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
