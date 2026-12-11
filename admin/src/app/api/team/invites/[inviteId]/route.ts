import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

export async function DELETE(
  request: Request,
  context: { params: Promise<{ inviteId: string }> },
) {
  try {
    const { inviteId } = await context.params;
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/team/invites/${encodeURIComponent(inviteId)}`,
      { method: "DELETE" },
    );
    return noStoreJson(result.data);
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
