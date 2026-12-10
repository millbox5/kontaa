import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { parsePlayListing, playListingErrors } from "@/lib/play/listing";
import { dispatchPlayPublish, listPlayRuns, playStatus } from "@/lib/play/server";

/**
 * Dispatches the Play publish workflow, or reports recent runs.
 *
 * No Play or GitHub credentials live here: the licensing server already has
 * the repository and token, and dispatches the same CI job a version tag runs.
 * The signed AAB and Google publishing credentials stay inside Actions.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(
        400,
        "Set LICENCE_SERVER_URL to the Python backend before publishing to Google Play.",
      );
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const listing = parsePlayListing(body);
    const errors = playListingErrors(listing);
    if (errors.length) throw new Forbidden(400, errors.join(" "));

    const run = await dispatchPlayPublish(listing, email);
    return json(run);
  } catch (error) {
    return jsonError(error);
  }
}

export async function GET(request: Request) {
  try {
    requireAdminIdentity(request);
    if (!licenceServerConfigured()) return json({ configured: false, runs: [] });
    const status = await playStatus();
    const runs = status.configured ? await listPlayRuns(10) : [];
    return json({ ...status, runs });
  } catch (error) {
    return jsonError(error);
  }
}
