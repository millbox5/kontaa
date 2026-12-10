import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";

interface AndroidRolloutState {
  enabled: boolean;
  shareToken: string | null;
}

function requireBackend() {
  if (!licenceServerConfigured()) {
    throw new Forbidden(400, "The Kontaa backend is not configured on this panel.");
  }
}

export async function GET(request: Request) {
  try {
    requireAdminIdentity(request);
    requireBackend();
    return json(await call<AndroidRolloutState>("/api/v1/admin/settings/android-rollout"));
  } catch (error) {
    return jsonError(error);
  }
}

export async function PUT(request: Request) {
  try {
    const { email: actor } = requireAdminIdentity(request, true);
    requireBackend();
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    if (typeof body.enabled !== "boolean") {
      throw new Forbidden(400, "Choose whether the Android rollout page should be enabled.");
    }
    const state = await call<AndroidRolloutState>(
      "/api/v1/admin/settings/android-rollout",
      {
        method: "PUT",
        body: {
          enabled: body.enabled,
          rotateLink: body.rotateLink === true,
        },
        actor,
      },
    );
    return json(state);
  } catch (error) {
    return jsonError(error);
  }
}
