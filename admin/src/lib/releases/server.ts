/**
 * App builds offered for auto-update, managed on the licensing server with
 * the shared admin token. Installed apps update themselves to the highest
 * version published for their platform.
 */

import { licenceAdminToken, licenceServerUrl, PanelConfigError } from "@/lib/env";
import { call } from "@/lib/licence/server";

export interface AppRelease {
  filename: string;
  version: string;
  platform: string;
  size: number;
  sha256: string;
  publishedAt: string;
  /** The build installed apps on this platform are updated to. */
  offered: boolean;
}

export interface ReleaseListing {
  releases: AppRelease[];
  platforms: Record<string, string[]>;
  githubImport: boolean;
}

export async function listReleases(): Promise<ReleaseListing> {
  return call<ReleaseListing>("/api/v1/admin/releases");
}

export async function importRelease(
  tag: string,
  actor: string,
): Promise<{ tag: string; imported: { filename: string }[] }> {
  return call("/api/v1/admin/releases/import", { body: { tag }, actor });
}

export async function deleteRelease(filename: string, actor: string): Promise<unknown> {
  return call(`/api/v1/admin/releases/${encodeURIComponent(filename)}`, {
    method: "DELETE",
    actor,
  });
}

export interface ReleaseDownload {
  jobId: string;
  state: "downloading" | "done" | "error";
  version: string;
  platform: string;
  filename: string | null;
  downloaded: number;
  total: number | null;
  error: string | null;
  release: AppRelease | null;
}

/** Asks the licensing server to fetch a build from a link, in the background. */
export async function startReleaseDownload(
  request: { url: string; version: string; platform: string; sha256?: string },
  actor: string,
): Promise<ReleaseDownload> {
  return call("/api/v1/admin/releases/download", { body: request, actor });
}

/** How far the server-side download has got, and whether it was published. */
export async function releaseDownloadStatus(jobId: string): Promise<ReleaseDownload> {
  return call(`/api/v1/admin/releases/download/${encodeURIComponent(jobId)}`);
}

/** Where an upload is streamed to, with the admin token attached. */
export function uploadTarget(params: URLSearchParams): { url: string; token: string } {
  const base = licenceServerUrl();
  if (!base) {
    throw new PanelConfigError("LICENCE_SERVER_URL is not set; releases are unavailable.");
  }
  return { url: `${base}/api/v1/admin/releases?${params.toString()}`, token: licenceAdminToken() };
}
