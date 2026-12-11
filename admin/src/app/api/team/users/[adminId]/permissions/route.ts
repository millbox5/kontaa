import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

export async function PUT(
  request: Request,
  context: { params: Promise<{ adminId: string }> },
) {
  try {
    const { adminId } = await context.params;
    const body: unknown = await request.json();
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/team/users/${encodeURIComponent(adminId)}/permissions`,
      { method: "PUT", body },
    );
    return noStoreJson(result.data);
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
