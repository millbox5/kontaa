/**
 * PocketBase's own backup system, driven from the panel.
 *
 * A backup is a `.zip` on the server's disk containing the database plus
 * `pb_data/storage`; restore replaces the live data with it. That is the whole
 * instance — every school at once — which is why this screen says so and why the
 * per-school export in `schools.ts` exists next to it.
 *
 * Downloads are proxied through the panel rather than handed to the browser as a
 * PocketBase URL. A download URL carries a files token that also reads every
 * stored file, so putting it in a page would give the browser more than the page
 * needs, and a link the operator forwards would outlive its usefulness.
 *
 * Where backups are kept and how many are retained are host settings
 * (`maxKeepBackupFiles` and the `backups` directory in `pb_data`), not panel
 * settings; the README records that.
 */

import type PocketBase from "pocketbase";

export interface BackupFile {
  key: string;
  size: number;
  modified: string;
}

export function listBackups(pb: PocketBase): Promise<BackupFile[]> {
  return pb.backups.getFullList();
}

/**
 * Creates a backup.
 *
 * PocketBase requires the name to be one path component: letters, digits, dot,
 * dash and underscore, ending in `.zip`. Anything else is rejected here rather
 * than passed on, because the server's message for a bad name is a validation
 * blob and an operator deserves a sentence.
 */
export async function createBackup(pb: PocketBase, requested: string): Promise<string> {
  const name = normaliseName(requested);
  await pb.backups.create(name);
  return name;
}

export function normaliseName(requested: string): string {
  const trimmed = requested.trim().replace(/\.zip$/i, "");
  const safe = trimmed
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 60);
  const stem = safe || `kontaa-${new Date().toISOString().slice(0, 19).replace(/[-:T]/g, "")}`;
  return `${stem}.zip`;
}

/**
 * A guard for the caller that has only a key from the request.
 *
 * A key becomes a path on the server's disk, so a value containing `/` or `..`
 * is not a hostile act to explain to the operator — it is simply refused.
 */
export function assertSafeKey(key: string): string {
  const value = key.trim();
  if (!/^[A-Za-z0-9._-]+\.zip$/.test(value) || value.includes("..")) {
    throw new Error("That backup name is not one this panel can act on.");
  }
  return value;
}

export function restoreBackup(pb: PocketBase, key: string): Promise<boolean> {
  return pb.backups.restore(assertSafeKey(key));
}

export function deleteBackup(pb: PocketBase, key: string): Promise<boolean> {
  return pb.backups.delete(assertSafeKey(key));
}

export interface BackupDownload {
  /** The zip as a stream: a backup is a file, not something to hold in memory. */
  body: ReadableStream<Uint8Array>;
  contentType: string;
  size: number | null;
}

/** Reads a backup's bytes so the panel can hand them over as its own download. */
export async function downloadBackup(
  pb: PocketBase,
  key: string,
): Promise<BackupDownload> {
  const safe = assertSafeKey(key);
  const token = await pb.files.getToken();
  const url = pb.backups.getDownloadURL(token, safe);
  const response = await fetch(url, { headers: { accept: "application/zip" }, cache: "no-store" });
  if (!response.ok) {
    throw new Error(`The backup server replied ${response.status} for "${safe}".`);
  }
  if (!response.body) {
    throw new Error(`The backup server sent no body for "${safe}".`);
  }
  const length = response.headers.get("content-length");
  return {
    body: response.body,
    contentType: response.headers.get("content-type") ?? "application/zip",
    size: length === null ? null : Number(length),
  };
}

/** `4.2 MB`, for a table where the exact byte count is noise. */
export function formatSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  const exponent = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
  const value = bytes / 1024 ** exponent;
  return `${value >= 10 ? value.toFixed(0) : value.toFixed(1)} ${units[exponent]}`;
}
