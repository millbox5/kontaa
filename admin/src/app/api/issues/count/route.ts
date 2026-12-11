import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

/** What the sidebar badge shows: how many problems are blocking someone. */
export async function GET(request: Request) {
  try {
    const result = await authorizedAdminRequest(
      request,
      "/api/v1/admin/support-issues?status=open&limit=1",
    );
    const payload = result.data as { counts?: { open?: number } };
    const attention = payload.counts?.open ?? 0;
    return noStoreJson({ attention, total: attention });
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
