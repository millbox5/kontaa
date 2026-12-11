import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

export async function GET(request: Request) {
  try {
    const result = await authorizedAdminRequest(request, "/api/v1/admin/team");
    return noStoreJson(result.data);
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}

export async function POST(request: Request) {
  try {
    const body: unknown = await request.json();
    const result = await authorizedAdminRequest(request, "/api/v1/admin/team/invites", {
      method: "POST",
      body,
    });
    return noStoreJson(result.data, { status: result.status });
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
