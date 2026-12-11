import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { illustrationUploadTarget } from "@/lib/content/server";
import { licenceServerConfigured, licenceServerUrl } from "@/lib/env";
import { currentAdminToken } from "@/lib/admin-session";

const TYPES = new Set(["image/png", "image/jpeg", "image/webp", "image/gif", "image/svg+xml"]);

/**
 * The published image, fetched through the panel so the preview works even
 * when the licensing server is only reachable from inside the deployment.
 */
export async function GET(request: Request) {
  try {
    requireAdminIdentity(request);
    const base = licenceServerUrl();
    if (!base) throw new Forbidden(400, "The licensing server is not configured on this panel.");
    const version = new URL(request.url).searchParams.get("v") ?? "";
    const query = /^[a-f0-9]{8,64}$/.test(version) ? `?v=${version}` : "";
    const response = await fetch(`${base}/api/v1/app/illustration${query}`, { cache: "no-store" });
    if (!response.ok || !response.body) throw new Forbidden(404, "No illustration is published.");
    return new Response(response.body, {
      headers: {
        "content-type": response.headers.get("content-type") ?? "application/octet-stream",
        "cache-control": "private, max-age=300",
        "x-content-type-options": "nosniff",
        "content-security-policy": "sandbox; default-src 'none'; style-src 'unsafe-inline'",
      },
    });
  } catch (error) {
    return jsonError(error);
  }
}

/** Passes the dashboard illustration from the browser to the licensing server. */
export async function PUT(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    requireAdminIdentity(request, true);
    const type = (request.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    if (!TYPES.has(type)) throw new Forbidden(415, "Upload a PNG, JPEG, WebP, GIF or SVG image.");
    if (!request.body) throw new Forbidden(400, "No image was sent.");

    const alt = (new URL(request.url).searchParams.get("alt") ?? "").slice(0, 200);
    const { url } = illustrationUploadTarget(alt);
    const { token } = await currentAdminToken();
    const response = await fetch(url, {
      method: "PUT",
      headers: { authorization: `Bearer ${token}`, "content-type": type },
      body: request.body,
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
      throw new Forbidden(response.status === 413 || response.status === 415 ? response.status : 400, detail);
    }
    return json(payload);
  } catch (error) {
    return jsonError(error);
  }
}
