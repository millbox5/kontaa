import { Forbidden, json, jsonError, requireAdminIdentity, requireConfirmation } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { deleteRelease, importRelease } from "@/lib/releases/server";

/** Imports a GitHub release's builds, or removes one build from the offer. */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    if (body.action === "import") {
      const tag = String(body.tag ?? "").trim();
      if (!/^v?\d+\.\d+\.\d+$/.test(tag)) {
        throw new Forbidden(400, "Give the release tag, e.g. v1.5.0.");
      }
      return json(await importRelease(tag, email));
    }
    if (body.action === "delete") {
      const filename = String(body.filename ?? "").trim();
      if (!filename) throw new Forbidden(400, "The build was not named.");
      requireConfirmation(body, filename);
      return json(await deleteRelease(filename, email));
    }
    throw new Forbidden(400, "Unknown action.");
  } catch (error) {
    return jsonError(error);
  }
}
