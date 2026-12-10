import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { parsePlayListing, playListingErrors } from "@/lib/play/listing";
import { dispatchPlayPublish, listPlayRuns, playStatus } from "@/lib/play/server";
import { logAction } from "@/lib/registry";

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
        "Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to publish to Google Play.",
      );
    }
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const listing = parsePlayListing(body);
    const errors = playListingErrors(listing);
    if (errors.length) throw new Forbidden(400, errors.join(" "));

    const run = await dispatchPlayPublish(listing, email);
    await logAction(pb, {
      actor: email,
      action: "play.publish",
      target: `${listing.track}/${listing.releaseStatus}`,
      note: `Screenshots: ${listing.generateScreenshots ? "regenerate" : "keep"}. ${run.url}`,
    });
    return json(run);
  } catch (error) {
    return jsonError(error);
  }
}

export async function GET(request: Request) {
  try {
    requireAdmin(request);
    if (!licenceServerConfigured()) return json({ configured: false, runs: [] });
    const status = await playStatus();
    const runs = status.configured ? await listPlayRuns(10) : [];
    return json({ ...status, runs });
  } catch (error) {
    return jsonError(error);
  }
}
