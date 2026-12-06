import { json, jsonError, requireAdmin } from "@/lib/auth";
import { loadIssues } from "@/lib/issues";

/** What the sidebar badge shows: how many problems are blocking someone. */
export async function GET(request: Request) {
  try {
    const { pb } = requireAdmin(request);
    const snapshot = await loadIssues(pb);
    return json({ attention: snapshot.attention, total: snapshot.issues.length });
  } catch (error) {
    return jsonError(error);
  }
}
