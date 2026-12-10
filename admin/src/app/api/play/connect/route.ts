import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { startPlayOAuth } from "@/lib/play/server";

/** Starts the Google OAuth flow without exposing tokens or client secrets to the browser. */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "Configure the licensing server before connecting Google Play.");
    }
    const { email } = requireAdminIdentity(request, true);
    const result = await startPlayOAuth(email);
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
