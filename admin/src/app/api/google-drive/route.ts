import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";
import { logAction } from "@/lib/registry";
import type { GoogleDrivePayload } from "@/lib/google-drive";

function requireBackend() {
  if (!licenceServerConfigured()) {
    throw new Forbidden(400, "The Kontaa backend is not configured on this panel.");
  }
}

export async function GET(request: Request) {
  try {
    requireAdmin(request);
    requireBackend();
    return json(await call<GoogleDrivePayload>("/api/v1/admin/google-drive/backups"));
  } catch (error) {
    return jsonError(error);
  }
}

export async function POST(request: Request) {
  try {
    const { pb, email: actor } = requireAdmin(request, true);
    requireBackend();
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const action = String(body.action ?? "");
    if (!["connect", "backup", "restore", "auto"].includes(action)) {
      throw new Forbidden(400, "Choose connect, backup, restore or auto.");
    }

    if (action === "connect") {
      return json(
        await call("/api/v1/admin/google-drive/oauth/start", {
          method: "POST",
          body: {},
          actor,
        }),
      );
    }
    const result = await call<{ status?: unknown; job?: { backupName?: string } }>(
      "/api/v1/admin/google-drive/backups",
      {
        method: "POST",
        body: {
          action,
          ...(typeof body.enabled === "boolean" ? { enabled: body.enabled } : {}),
          ...(typeof body.retentionDays === "number" ? { retentionDays: body.retentionDays } : {}),
          ...(typeof body.backupId === "string" ? { backupId: body.backupId } : {}),
          ...(typeof body.confirmName === "string" ? { confirmName: body.confirmName } : {}),
        },
        actor,
      },
    );
    await logAction(pb, {
      actor,
      action: action === "auto" ? "backup.drive.auto" : `backup.drive.${action}`,
      target: String(body.confirmName ?? "Google Drive"),
    });
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}

export async function DELETE(request: Request) {
  try {
    const { email: actor } = requireAdmin(request, true);
    requireBackend();
    const result = await call<{ ok: boolean }>("/api/v1/admin/google-drive", {
      method: "DELETE",
      actor,
    });
    const { pb } = requireAdmin(request, true);
    await logAction(pb, {
      actor,
      action: "backup.drive.disconnect",
      target: "Google Drive",
    });
    return json(result);
  } catch (error) {
    return jsonError(error);
  }
}
