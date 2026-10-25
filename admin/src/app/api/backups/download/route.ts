import { jsonError, requireAdmin } from "@/lib/auth";
import { assertSafeKey, downloadBackup } from "@/lib/backups";

/**
 * Streams one backup zip through the panel.
 *
 * The PocketBase download URL carries a files token that reads every stored
 * file, so it is used here and never shown. An <a href> straight to the panel
 * keeps the browser's own session cookie, which is all this needs.
 */
export async function GET(request: Request) {
  try {
    const { pb } = requireAdmin(request);
    const url = new URL(request.url);
    const key = assertSafeKey(url.searchParams.get("key") ?? "");
    const file = await downloadBackup(pb, key);
    const headers = new Headers({
      "content-type": file.contentType,
      "content-disposition": `attachment; filename="${key}"`,
      "cache-control": "no-store",
    });
    if (file.size !== null && Number.isFinite(file.size)) {
      headers.set("content-length", String(file.size));
    }

    return new Response(file.body, { headers });
  } catch (error) {
    return jsonError(error);
  }
}
