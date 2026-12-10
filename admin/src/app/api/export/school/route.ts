import { NextResponse } from "next/server";

import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";

/**
 * One school's rows as a JSON download.
 *
 * A portable per-school file, which is what a school can actually be given back
 * later and what an operator can sanity-check against the app's own counts. It
 * also works when the host forbids the whole-instance zip.
 */
export async function GET(request: Request) {
  const wanted = (new URL(request.url).searchParams.get("school") ?? "").trim();
  if (!wanted) {
    return NextResponse.json({ error: "Name the school to export." }, { status: 400 });
  }
  try {
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/schools/${encodeURIComponent(wanted)}/export`,
    );
    const code = wanted.replace(/[^A-Za-z0-9._-]/g, "-");
    return new Response(JSON.stringify(result.data, null, 2), {
      headers: {
        "content-type": "application/json; charset=utf-8",
        "content-disposition": `attachment; filename="kontaa-${code}-export.json"`,
        "cache-control": "no-store",
      },
    });
  } catch (error) {
    const result = backendError(error);
    return NextResponse.json({ error: result.message }, { status: result.status });
  }
}
