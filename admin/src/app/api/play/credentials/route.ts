import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import {
  playCredentialStatus,
  savePlayCredentials,
  type PlayCredentialField,
} from "@/lib/play/server";
import { logAction } from "@/lib/registry";

/**
 * Saves Play credentials into the repository's GitHub Actions secrets.
 *
 * The panel is a pass-through with a bouncer: values are checked for shape and
 * size, forwarded to the licensing server, and dropped — the server encrypts
 * each one for GitHub, which stores them write-only. Nothing here can show a
 * value again, only its name and last-replaced date. The audit row names the
 * fields that were written, never what was written.
 */

type ManualCredentialField = Exclude<PlayCredentialField, "oauth_credentials_json">;

const FIELDS: Record<ManualCredentialField, number> = {
  service_account_json: 32_000,
  keystore_base64: 96_000,
  keystore_password: 256,
  key_alias: 128,
  key_password: 256,
};

export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(
        400,
        "Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to save Play credentials.",
      );
    }
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const values: Partial<Record<PlayCredentialField, string>> = {};
    for (const field of Object.keys(FIELDS) as ManualCredentialField[]) {
      const raw = body[field];
      if (raw === undefined || raw === null || String(raw).trim() === "") continue;
      const value = String(raw);
      if (value.length > FIELDS[field]) {
        throw new Forbidden(
          400,
          `The ${field.replace(/_/g, " ")} is ${value.length} characters; the limit is ${FIELDS[field]}.`,
        );
      }
      values[field] = value;
    }
    const written = Object.keys(values) as PlayCredentialField[];
    if (!written.length) {
      throw new Forbidden(400, "Nothing was pasted or chosen — leave a field empty to keep it untouched.");
    }

    const status = await savePlayCredentials(values, email);
    await logAction(pb, {
      actor: email,
      action: "play.credentials",
      target: `github:${status.repo}`,
      note: `Wrote ${written.join(", ")} as Actions secrets (values never stored here).`,
    });
    return json(status);
  } catch (error) {
    return jsonError(error);
  }
}

export async function GET(request: Request) {
  try {
    requireAdmin(request);
    if (!licenceServerConfigured()) return json({ configured: false, repo: "", credentials: [] });
    return json(await playCredentialStatus());
  } catch (error) {
    return jsonError(error);
  }
}
