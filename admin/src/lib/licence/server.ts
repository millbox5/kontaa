/**
 * Client for the server-managed licensing authority.
 *
 * The panel never talks to MySQL directly. It presents a shared admin token to
 * the Python service, which owns seats, codes, devices and audit rows. Keeping
 * that boundary means the panel cannot accidentally bypass a seat limit.
 */

import {
  licenceAdminToken,
  licenceServerUrl,
  PanelConfigError,
} from "@/lib/env";

export interface ServerLicence {
  licenceId: string;
  schoolCode: string;
  schoolName: string;
  plan: string;
  seats: number;
  seatsUsed: number;
  seatsAvailable: number;
  issuedAt: string;
  expiresAt: string;
  status: string;
  durationLabel: string;
  features: string[];
  issuedTo: string;
  notes: string;
  revokedAt: string | null;
  revokedReason: string;
  suspendedAt: string | null;
  suspendedReason: string;
  codes: ServerCode[];
  devices: ServerDevice[];
  planCode?: string | null;
}

export interface ServerCode {
  codeId: string;
  seatNo: number;
  status: string;
  deviceName: string;
  activatedAt: string | null;
  lastSeenAt: string | null;
}

export interface ServerDevice {
  deviceId: string;
  seatId: string | null;
  name: string;
  machineId: string;
  status: string;
  appVersion: string;
  activatedAt: string | null;
  lastSeenAt: string | null;
  revokedReason: string;
}

export interface ServerIssueResult {
  licence: ServerLicence;
  codes: { code: string; codeId: string; seatNo: number }[];
}

function baseUrl(): string {
  const url = licenceServerUrl();
  if (!url) {
    throw new PanelConfigError(
      "LICENCE_SERVER_URL is not set; server licensing is disabled.",
    );
  }
  return url;
}

/** Calls the licensing authority with the shared admin token. */
export async function call<T>(
  path: string,
  init: { method?: string; body?: unknown; actor?: string } = {},
): Promise<T> {
  const method = init.method ?? (init.body === undefined ? "GET" : "POST");
  const response = await fetch(`${baseUrl()}${path}`, {
    method,
    headers: {
      accept: "application/json",
      "X-Admin-Token": licenceAdminToken(),
      ...(init.actor ? { "X-Admin-Actor": init.actor } : {}),
      ...(init.body === undefined ? {} : { "content-type": "application/json" }),
    },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
    cache: "no-store",
  });

  const text = await response.text();
  let payload: unknown = {};
  try {
    payload = text ? JSON.parse(text) : {};
  } catch {
    payload = { detail: text.slice(0, 300) };
  }
  if (!response.ok) {
    const detail =
      typeof payload === "object" && payload && "detail" in payload
        ? String((payload as { detail: unknown }).detail)
        : `The licensing server replied ${response.status}.`;
    throw new Error(detail);
  }
  return payload as T;
}

export async function issueServerLicence(
  request: {
    schoolCode: string;
    schoolName: string;
    plan: string;
    seats: number;
    issuedTo: string;
    notes: string;
    durationDays: number | null;
    /** Present for demo terms under a day; overrides durationDays. */
    durationSeconds?: number | null;
    actor: string;
  },
): Promise<ServerIssueResult> {
  return call<ServerIssueResult>("/api/v1/admin/licences", {
    body: {
      schoolCode: request.schoolCode,
      schoolName: request.schoolName,
      plan: request.plan,
      seats: request.seats,
      issuedTo: request.issuedTo,
      notes: request.notes,
      ...(request.durationSeconds != null
        ? { durationSeconds: request.durationSeconds }
        : request.durationDays === null
          ? { validUntil: "9999-12-31T00:00:00Z" }
          : { durationDays: request.durationDays }),
    },
    actor: request.actor,
  });
}

export async function listServerLicences(): Promise<ServerLicence[]> {
  const payload = await call<{ licences: ServerLicence[] }>(
    "/api/v1/admin/licences?limit=200",
  );
  return payload.licences;
}

export async function serverLicenceAction(
  action: string,
  licenceId: string,
  extra: Record<string, unknown> = {},
  actor = "admin",
): Promise<unknown> {
  const paths: Record<string, string> = {
    revoke: "revoke",
    suspend: "suspend",
    resume: "resume",
    extend: "extend",
  };
  if (action === "revoke" || action === "suspend") {
    return call(`/api/v1/admin/licences/${licenceId}/${paths[action]}`, {
      body: { reason: String(extra.reason ?? "") },
      actor,
    });
  }
  if (action === "resume") {
    return call(`/api/v1/admin/licences/${licenceId}/resume`, {
      body: {},
      actor,
    });
  }
  if (action === "extend") {
    return call(`/api/v1/admin/licences/${licenceId}/extend`, {
      body: { days: Number(extra.days ?? 0) },
      actor,
    });
  }
  if (action === "seats") {
    return call(`/api/v1/admin/licences/${licenceId}/seats`, {
      body: { seats: Number(extra.seats ?? 0) },
      actor,
    });
  }
  if (action === "revokeDevice") {
    return call(
      `/api/v1/admin/licences/${licenceId}/devices/${String(extra.deviceId)}/revoke`,
      { body: { reason: String(extra.reason ?? "") }, actor },
    );
  }
  if (action === "approveDevice") {
    return call(
      `/api/v1/admin/licences/${licenceId}/devices/${String(extra.deviceId)}/approve`,
      { body: {}, actor },
    );
  }
  if (action === "reissueCode") {
    return call(
      `/api/v1/admin/licences/${licenceId}/codes/${String(extra.codeId)}/reissue`,
      { body: {}, actor },
    );
  }
  if (action === "revokeCode") {
    return call(
      `/api/v1/admin/licences/${licenceId}/codes/${String(extra.codeId)}/revoke`,
      { body: {}, actor },
    );
  }
  throw new Error(`Unknown licensing action "${action}".`);
}
