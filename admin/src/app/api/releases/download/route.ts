import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import {
  releaseDownloadStatus,
  startReleaseDownload,
} from "@/lib/releases/server";

/**
 * Downloads a build from a URL on the licensing server, or reports how far it
 * has got. The file never passes through the browser: the panel only sees a
 * job id and byte counters.
 */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    const url = String(body.url ?? "").trim();
    const version = String(body.version ?? "").trim();
    const platform = String(body.platform ?? "").trim();
    const sha256 = String(body.sha256 ?? "").trim();
    if (!/^https?:\/\/\S+$/i.test(url)) {
      throw new Forbidden(400, "Paste a direct http(s) link to the build file.");
    }
    if (!/^\d+\.\d+\.\d+$/.test(version)) {
      throw new Forbidden(400, "Give the version as three numbers, e.g. 1.6.0.");
    }
    if (!platform) throw new Forbidden(400, "Choose the platform.");

    return json(
      await startReleaseDownload(
        { url, version, platform, ...(sha256 ? { sha256 } : {}) },
        email,
      ),
    );
  } catch (error) {
    return jsonError(error);
  }
}

export async function GET(request: Request) {
  try {
    requireAdminIdentity(request);
    const job = new URL(request.url).searchParams.get("job")?.trim();
    if (!job) throw new Forbidden(400, "The download job was not named.");
    return json(await releaseDownloadStatus(job));
  } catch (error) {
    return jsonError(error);
  }
}
