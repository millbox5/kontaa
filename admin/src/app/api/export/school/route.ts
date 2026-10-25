import { Forbidden, jsonError, requireAdmin } from "@/lib/auth";
import { exportSchool, resolveSchool } from "@/lib/schools";

/**
 * One school's rows as a JSON download.
 *
 * A portable per-school file, which is what a school can actually be given back
 * later and what an operator can sanity-check against the app's own counts. It
 * also works when the host forbids the whole-instance zip.
 */
export async function GET(request: Request) {
  try {
    const { pb } = requireAdmin(request);
    const url = new URL(request.url);
    const wanted = (url.searchParams.get("school") ?? "").trim();
    if (!wanted) throw new Forbidden(400, "Name the school to export.");

    const school = await resolveSchool(pb, wanted);
    if (!school) {
      throw new Forbidden(404, `No school matches "${wanted}". Check the code.`);
    }

    const payload = await exportSchool(pb, school);
    const code = String(school.code ?? school.id).replace(/[^A-Za-z0-9._-]/g, "-");

    return new Response(JSON.stringify(payload, null, 2), {
      headers: {
        "content-type": "application/json; charset=utf-8",
        "content-disposition": `attachment; filename="kontaa-${code}-export.json"`,
        "cache-control": "no-store",
      },
    });
  } catch (error) {
    return jsonError(error);
  }
}
