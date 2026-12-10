import { json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { call } from "@/lib/licence/server";

/**
 * SMTP account used by the backend to email sign-in / password codes.
 *
 * The panel owns the form; the values live on the backend (its ``app_settings``
 * table) so a school can switch from log-only codes to real email without a
 * redeploy. The password is write-only — the backend never returns it, only
 * whether one is set.
 */

interface SmtpState {
  host: string;
  port: number;
  username: string;
  passwordSet: boolean;
  sender: string;
  starttls: boolean;
  timeoutSeconds: number;
  configured: boolean;
  deliveryChannel: string;
}

export async function PUT(request: Request) {
  try {
    const { email: actor } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    if (body.action === "test") {
      const result = await call<{ ok: boolean; message: string }>(
        "/api/v1/admin/settings/smtp/test",
        { method: "POST", body: { to: String(body.to ?? "").trim() }, actor },
      );
      return json(result);
    }

    const payload = {
      host: String(body.host ?? "").trim(),
      port: Number(body.port ?? 587) || 587,
      username: String(body.username ?? "").trim(),
      // Only send the password when the operator typed one, so saving the form
      // without re-typing it keeps the stored secret.
      ...(typeof body.password === "string" && body.password.length > 0
        ? { password: body.password }
        : {}),
      sender: String(body.sender ?? "").trim(),
      starttls: body.starttls !== false,
      timeoutSeconds: Number(body.timeoutSeconds ?? 15) || 15,
    };

    const state = await call<SmtpState>("/api/v1/admin/settings/smtp", {
      method: "PUT",
      body: payload,
      actor,
    });
    return json({ ok: true, smtp: state });
  } catch (error) {
    return jsonError(error);
  }
}
