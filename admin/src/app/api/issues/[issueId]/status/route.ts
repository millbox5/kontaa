import { authorizedAdminRequest, backendError } from "@/lib/admin-backend";
import { noStoreJson } from "@/lib/http";

const STATUSES = new Set(["open", "resolved", "dismissed"]);

export async function POST(
  request: Request,
  context: { params: Promise<{ issueId: string }> },
) {
  try {
    const { issueId } = await context.params;
    if (!/^\d+$/u.test(issueId)) {
      return noStoreJson({ error: "Issue id must be a number." }, { status: 400 });
    }
    const body: unknown = await request.json();
    if (
      typeof body !== "object" ||
      body === null ||
      !("status" in body) ||
      typeof body.status !== "string" ||
      !STATUSES.has(body.status)
    ) {
      return noStoreJson({ error: "Choose a valid issue status." }, { status: 400 });
    }
    const result = await authorizedAdminRequest(
      request,
      `/api/v1/admin/support-issues/${issueId}/status`,
      { method: "POST", body },
    );
    return noStoreJson(result.data);
  } catch (error) {
    const result = backendError(error);
    return noStoreJson({ error: result.message }, { status: result.status });
  }
}
