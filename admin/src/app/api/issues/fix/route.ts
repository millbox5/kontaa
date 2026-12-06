import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { parseFixRequest, runFix } from "@/lib/issue-fixes";
import { LicenceInputError } from "@/lib/licence/activation";

/** One click on the Issues board: activate, add a seat, restore, free, dismiss. */
export async function POST(request: Request) {
  try {
    const { pb, email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const result = await runFix(pb, email, parseFixRequest(body));
    return json({ ok: true, ...result });
  } catch (error) {
    if (error instanceof LicenceInputError) {
      return jsonError(new Forbidden(400, error.message));
    }
    return jsonError(error);
  }
}
