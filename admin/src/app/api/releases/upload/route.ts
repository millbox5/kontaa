import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { uploadTarget } from "@/lib/releases/server";
import { currentAdminToken } from "@/lib/admin-session";

/**
 * Streams an app build from the browser to the licensing server.
 *
 * The body is passed through as it arrives, never buffered here, so a 100 MB
 * build costs this server no memory. The proxy does not run on /api routes,
 * so nothing in front of this handler buffers it either.
 */
export async function PUT(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    requireAdminIdentity(request, true);
    const incoming = new URL(request.url).searchParams;
    const params = new URLSearchParams();
    for (const key of ["version", "platform", "filename", "sha256"]) {
      const value = incoming.get(key);
      if (value) params.set(key, value);
    }
    if (!params.get("version") || !params.get("platform") || !params.get("filename")) {
      throw new Forbidden(400, "Choose the platform, the version and the file.");
    }
    if (!request.body) throw new Forbidden(400, "No file was sent.");

    const { url } = uploadTarget(params);
    const { token } = await currentAdminToken();
    const response = await fetch(url, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${token}`,
        "content-type": "application/octet-stream",
      },
      body: request.body,
      // Required by Node's fetch to stream a request body.
      duplex: "half",
    } as RequestInit & { duplex: "half" });
    const text = await response.text();
    let payload: unknown = {};
    try {
      payload = text ? JSON.parse(text) : {};
    } catch {
      payload = { detail: text.slice(0, 300) };
    }
    if (!response.ok) {
      const detail =
        typeof payload === "object" && payload && "detail" in payload
          ? String((payload as { detail: unknown }).detail)
          : `The licensing server replied ${response.status}.`;
      throw new Forbidden(response.status === 413 ? 413 : 400, detail);
    }
    return json(payload);
  } catch (error) {
    return jsonError(error);
  }
}
