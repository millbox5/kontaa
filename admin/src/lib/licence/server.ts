/**
 * Client for the Python backend's Admin API.
 *
 * The panel never talks to MySQL directly. Its sealed Admin session is
 * presented to the Python service, which owns the records and enforces the
 * business rules.
 */

import {
  licenceServerUrl,
  PanelConfigError,
} from "@/lib/env";
import { currentAdminToken } from "@/lib/admin-session";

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
  /** Phones paired from a computer by QR code; they hold no seat. */
  phonesUsed?: number;
  phonesAllowed?: number;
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
  /** "computer" holds a seat; "phone" was paired from one by QR code. */
  kind?: string;
  /** Name of the computer that paired this phone. */
  pairedBy?: string;
}

/** One line of a licence's audit trail. */
export interface ServerEvent {
  id: number;
  event: string;
  licenceId: string | null;
  deviceId: string | null;
  actor: string;
  ip: string;
  detail: string;
  createdAt: string;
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

/** Calls the Python Admin API with the signed-in operator's session token. */
export async function call<T>(
  path: string,
  init: { method?: string; body?: unknown; actor?: string } = {},
): Promise<T> {
  const method = init.method ?? (init.body === undefined ? "GET" : "POST");
  const { token } = await currentAdminToken();
  const response = await fetch(`${baseUrl()}${path}`, {
    method,
    headers: {
      accept: "application/json",
      authorization: `Bearer ${token}`,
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
    throw new Error(detailFrom(payload, response.status));
  }
  return payload as T;
}

/** Turns FastAPI's `detail` (a string or a validation-error list) into a sentence. */
function detailFrom(payload: unknown, status: number): string {
  if (!payload || typeof payload !== "object" || !("detail" in payload)) {
    return `The licensing server replied ${status}.`;
  }
  const detail = (payload as { detail: unknown }).detail;
  // FastAPI's own 404 for a route it does not have: the backend predates the
  // panel. Say so, instead of a bare "Not Found" that reads like a missing row.
  if (status === 404 && detail === "Not Found") {
    return (
      "The Kontaa server does not have this feature yet: it is running an older " +
      "build than the panel. Redeploy the backend (api.kontaa.kaascan.com) and reload."
    );
  }
  if (typeof detail === "string" && detail.trim()) return detail;
  if (Array.isArray(detail)) {
    const parts = detail.flatMap((item) => {
      if (!item || typeof item !== "object") return [];
      const field = Array.isArray((item as { loc?: unknown }).loc)
        ? ((item as { loc: unknown[] }).loc.slice(-1)[0] as string)
        : "";
      const message = (item as { msg?: unknown }).msg;
      if (typeof message !== "string") return [];
      return [field ? `${field}: ${message}` : message];
    });
    if (parts.length) return parts.join("; ");
  }
  return `The licensing server replied ${status}.`;
}

export async function issueServerLicence(
  request: {
    schoolCode: string;
    schoolName: string;
    plan: string;
    seats: number;
    email?: string;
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
      ...(request.email ? { email: request.email } : {}),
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

/** The most recent audit events across all licences, newest first. */
export async function listServerEvents(limit = 300): Promise<ServerEvent[]> {
  const payload = await call<{ events: ServerEvent[] }>(
    `/api/v1/admin/licence-events?limit=${limit}`,
  );
  return payload.events;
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
