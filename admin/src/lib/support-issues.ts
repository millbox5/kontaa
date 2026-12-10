import { call } from "@/lib/licence/server";

export type SupportIssueStatus = "open" | "resolved" | "dismissed";

export interface SupportIssue {
  id: number;
  reason: string;
  schoolCode: string;
  installId: string;
  machineId: string;
  deviceLabel: string;
  appVersion: string;
  kind: string;
  message: string;
  status: SupportIssueStatus;
  occurrences: number;
  firstSeen: string | null;
  lastSeen: string | null;
  resolvedAt: string | null;
  resolvedBy: string;
  resolution: string;
}

export interface SupportIssueListing {
  issues: SupportIssue[];
  counts: Record<SupportIssueStatus, number>;
}

export async function listSupportIssues(status: SupportIssueStatus): Promise<SupportIssueListing> {
  return call<SupportIssueListing>(
    `/api/v1/admin/support-issues?status=${status}&limit=500`,
  );
}
