import { NextResponse } from "next/server";

import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";

export async function GET(request: Request) {
  const query = new URL(request.url).searchParams.toString();
  try {
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/records${query ? `?${query}` : ""}`,
    );
    return NextResponse.json(result.data, {
      headers: { "cache-control": "no-store" },
    });
  } catch (error) {
    const result = backendError(error);
    return NextResponse.json({ error: result.message }, { status: result.status });
  }
}

export function POST() {
  return NextResponse.json(
    { error: "Records are read-only in the Admin panel. Make changes in the app." },
    { status: 405, headers: { allow: "GET" } },
  );
}
