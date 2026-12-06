/**
 * Gathers the facts the issue rules need and runs them.
 *
 * Each source is read on its own and a failure becomes a note on the board
 * rather than a blank page: PocketBase being slow must not hide a payment
 * problem, and an old licensing server without the issue table must not hide
 * the detected ones.
 */

import type PocketBase from "pocketbase";

import { isRemoved } from "@/lib/deletions";
import { licenceServerConfigured } from "@/lib/env";
import { listLicenceDevices, schoolLicence } from "@/lib/licence/activation";
import { call } from "@/lib/licence/server";
import { listPayments } from "@/lib/payments/server";
import { text } from "@/lib/records";
import { listReleases } from "@/lib/releases/server";
import { listSchools } from "@/lib/schools";
import {
  deriveIssues,
  needsAttention,
  type DeviceFact,
  type PanelIssue,
  type PaymentFact,
  type RecordedIssue,
  type ReleaseFact,
  type SchoolFact,
} from "@/lib/issues-model";

export type SourceName = "schools" | "devices" | "payments" | "releases" | "reported";

export interface SourceState {
  state: "ok" | "error" | "off";
  message: string;
}

export interface IssuesSnapshot {
  issues: PanelIssue[];
  attention: number;
  generatedAt: number;
  /** Totals from the licensing server's issue table, when it answered. */
  recordedCounts: { open: number; resolved: number; dismissed: number } | null;
  sources: Record<SourceName, SourceState>;
}

const OK: SourceState = { state: "ok", message: "" };
const OFF: SourceState = { state: "off", message: "The licensing server is not configured." };

/** Several tabs and the sidebar badge ask within seconds of each other. */
const CACHE_MS = 8_000;
let cached: { at: number; snapshot: IssuesSnapshot } | null = null;

export function invalidateIssues(): void {
  cached = null;
}

function failure(error: unknown, fallback: string): SourceState {
  const message = error instanceof Error && error.message ? error.message : fallback;
  return { state: "error", message };
}

function relation(value: unknown): string {
  if (Array.isArray(value)) return String(value[0] ?? "");
  return typeof value === "string" ? value : "";
}

async function attempt<T>(work: Promise<T>, fallback: string): Promise<[T | null, SourceState]> {
  try {
    return [await work, OK];
  } catch (error) {
    return [null, failure(error, fallback)];
  }
}

export async function loadIssues(
  pb: PocketBase,
  options: { fresh?: boolean } = {},
): Promise<IssuesSnapshot> {
  const now = Date.now();
  if (!options.fresh && cached && now - cached.at < CACHE_MS) return cached.snapshot;

  const server = licenceServerConfigured();
  const [[schoolRows, schoolsState], [deviceRows, devicesState]] = await Promise.all([
    attempt(listSchools(pb), "Schools could not be read."),
    attempt(listLicenceDevices(pb), "Computers could not be read."),
  ]);
  const [[payments, paymentsState], [releases, releasesState], [reported, reportedState]] =
    server
      ? await Promise.all([
          attempt(listPayments(), "Payments could not be read."),
          attempt(listReleases(), "Releases could not be read."),
          attempt(
            call<{
              issues: RecordedIssue[];
              counts: { open: number; resolved: number; dismissed: number };
            }>("/api/v1/admin/support-issues?status=open&limit=500"),
            "Reported problems could not be read.",
          ),
        ])
      : [
          [null, OFF] as [null, SourceState],
          [null, OFF] as [null, SourceState],
          [null, OFF] as [null, SourceState],
        ];

  const schools: SchoolFact[] = (schoolRows ?? [])
    .filter((row) => !isRemoved(row))
    .map((row) => {
      const licence = schoolLicence(row);
      return {
        id: row.id,
        code: text(row, "code") || row.id,
        name: text(row, "name") || text(row, "code") || row.id,
        active: licence.active,
        seats: licence.seats,
        plan: licence.plan,
      };
    });

  const devices: DeviceFact[] = (deviceRows ?? []).map((row) => ({
    id: row.id,
    schoolId: relation(row.school),
    label: text(row, "device_label"),
    kind: text(row, "kind") || "computer",
    status: text(row, "status") || "active",
    appVersion: text(row, "app_version"),
    installId: text(row, "install_id"),
    lastSeenAt: text(row, "last_seen_at"),
  }));

  const paymentFacts: PaymentFact[] = (payments ?? []).map((p) => ({
    id: p.id,
    schoolCode: p.school_code,
    schoolName: p.school_name,
    status: p.status,
    amount: p.amount,
    months: p.months,
    createdAt: p.created_at,
    paidAt: p.paid_at,
    fulfilledAt: p.fulfilled_at,
  }));

  const releaseFacts: ReleaseFact[] = (releases?.releases ?? [])
    .filter((release) => release.offered)
    .map((release) => ({ platform: release.platform, version: release.version }));

  const issues = deriveIssues({
    now,
    schools,
    devices,
    payments: paymentFacts,
    recorded: reported?.issues ?? [],
    releases: releaseFacts,
  });

  const snapshot: IssuesSnapshot = {
    issues,
    attention: issues.filter(needsAttention).length,
    generatedAt: now,
    recordedCounts: reported?.counts ?? null,
    sources: {
      schools: schoolsState,
      devices: devicesState,
      payments: paymentsState,
      releases: releasesState,
      reported: reportedState,
    },
  };
  cached = { at: now, snapshot };
  return snapshot;
}
