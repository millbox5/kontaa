import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

export async function POST(
  request: Request,
  context: { params: Promise<{ adminId: string }> },
) {
  try {
    const { adminId } = await context.params;
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/team/users/${encodeURIComponent(adminId)}/deactivate`,
      { method: "POST", body: {} },
    );
    return noStoreJson(result.data);
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
