import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { startPlayOAuth } from "@/lib/play/server";
import { logAction } from "@/lib/registry";

/** Starts the Google OAuth flow without exposing tokens or client secrets to the browser. */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "Configure the licensing server before connecting Google Play.");
    }
    const { pb, email } = requireAdmin(request, true);
    const result = await startPlayOAuth(email);
    await logAction(pb, {
      actor: email,
      action: "play.oauth.start",
      target: "Google Play",
      note: "Started Google OAuth consent.",
    });
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
