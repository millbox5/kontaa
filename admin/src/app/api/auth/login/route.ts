import { backendAdminRequest, backendError } from "@/lib/admin-backend";
import { NextResponse } from "next/server";

export async function POST(request: Request) {
  try {
    const body: unknown = await request.json();
    const response = await backendAdminRequest("/api/v1/admin/auth/login", {
      method: "POST",
      body,
    });
    return NextResponse.json(response.data, { status: response.status });
  } catch (error) {
    const result = backendError(error);
    return NextResponse.json({ error: result.message }, { status: result.status });
  }
}
