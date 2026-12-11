import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import { licenceServerConfigured } from "@/lib/env";
import {
  createRolloutLink,
  revokeRolloutLink,
  rolloutOverview,
  rolloutRun,
} from "@/lib/fleet/server";

function ensureConfigured() {
  if (!licenceServerConfigured()) {
    throw new Forbidden(400, "The licensing server is not configured on this panel.");
  }
}

/**
 * Live view for the IT rollout page: every link and recent run, or with
 * `?run=<id>&after=<event id>` one run and the log lines after that id.
 */
export async function GET(request: Request) {
  try {
    ensureConfigured();
    requireAdminIdentity(request);
    const url = new URL(request.url);
    const run = url.searchParams.get("run");
    if (run) {
      if (!/^[a-f0-9]{8,32}$/.test(run)) throw new Forbidden(400, "That run id is not valid.");
      const after = Number(url.searchParams.get("after") ?? "0") || 0;
      return json(await rolloutRun(run, Math.max(0, Math.floor(after))));
    }
    return json(await rolloutOverview());
  } catch (error) {
    return jsonError(error);
  }
}

/** Creates a rollout command, or switches one off. */
export async function POST(request: Request) {
  try {
    ensureConfigured();
    const { email } = requireAdminIdentity(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;

    if (body.action === "create") {
      const expiresDays = Number(body.expiresDays ?? 7);
      if (!Number.isInteger(expiresDays) || expiresDays < 0 || expiresDays > 365) {
        throw new Forbidden(400, "Choose how long the command works: up to 365 days.");
      }
      const schoolCode = String(body.schoolCode ?? "").trim();
      if (schoolCode.length > 64) throw new Forbidden(400, "That school code is too long.");
      return json(
        await createRolloutLink(
          {
            label: String(body.label ?? "").trim().slice(0, 120),
            schoolCode,
            expiresDays,
            sync: body.sync !== false,
            update: body.update !== false,
            relaunch: body.relaunch !== false,
          },
          email,
        ),
      );
    }
    if (body.action === "revoke") {
      const code = String(body.code ?? "").trim();
      if (!/^[a-z0-9]{6,32}$/.test(code)) throw new Forbidden(400, "The command was not named.");
      return json(await revokeRolloutLink(code, email));
    }
    throw new Forbidden(400, "Unknown action.");
  } catch (error) {
    return jsonError(error);
  }
}
