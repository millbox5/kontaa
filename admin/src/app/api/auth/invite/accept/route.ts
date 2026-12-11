import { backendAdminRequest, backendError } from "@/lib/admin-backend";
import { NextResponse } from "next/server";

export async function POST(request: Request) {
  try {
    const body: unknown = await request.json();
    const result = await backendAdminRequest("/api/v1/admin/team/invites/accept", {
      method: "POST",
      body,
    });
    return NextResponse.json(result.data);
  } catch (error) {
    const result = backendError(error);
    return NextResponse.json({ error: result.message }, { status: result.status });
  }
}
