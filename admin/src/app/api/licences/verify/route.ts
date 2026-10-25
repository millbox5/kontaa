import { json, jsonError, requireAdmin } from "@/lib/auth";
import { licencePublicKey } from "@/lib/env";
import { verifyLicence } from "@/lib/licence/signer";

/**
 * Checks a key against the public half the app ships.
 *
 * Answering "will this activate?" from the signing key would prove nothing,
 * because the app verifies with the public one — the two could drift and only
 * the school would find out. This is read-only and needs a session, so the panel
 * is not an open oracle for anyone who finds the URL.
 */
export async function POST(request: Request) {
  try {
    requireAdmin(request);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const key = String(body.key ?? "");
    const result = verifyLicence(key, await licencePublicKey());
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
