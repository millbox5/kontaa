import {
  Forbidden,
  json,
  jsonError,
  requireAdmin,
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
    const { email } = requireAdmin(request, true);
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

    let expiresAt: string | undefined;
    if (action === "extend") {
      const days = Number(body.days ?? 0);
      if (!Number.isFinite(days) || days < 1 || days > 36500) {
        throw new Forbidden(400, "Give a number of days between 1 and 36500.");
      }
      const base = new Date();
      base.setUTCDate(base.getUTCDate() + Math.round(days));
      expiresAt = base.toISOString();
    }

    const result = await serverLicenceAction(
      action,
      licenceId,
      {
        reason,
        deviceId: body.deviceId,
        codeId: body.codeId,
        expiresAt,
      },
      email,
    );
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
