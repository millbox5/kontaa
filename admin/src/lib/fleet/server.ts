/**
 * IT rollout: the one-line Kontaa CLI a school's IT person pastes into a
 * terminal. The licensing server owns the links, runs and their logs; the panel
 * reads them with the shared admin token, like app releases.
 */

import { call } from "@/lib/licence/server";

export interface RolloutCommands {
  /** For cmd.exe, PowerShell or Windows Terminal, Windows 7 and later. */
  windows: string;
  linux: string;
  /** The same, with sudo, so every Linux user on the computer is covered. */
  linuxAllUsers: string;
  linuxWget: string;
}

export interface RolloutLink {
  code: string;
  label: string;
  schoolCode: string;
  createdAt: string;
  createdBy: string;
  expiresAt: string | null;
  revokedAt: string | null;
  state: "active" | "expired" | "revoked";
  sync: boolean;
  update: boolean;
  relaunch: boolean;
  runs: number;
  commands: RolloutCommands;
}

export interface RolloutReplay {
  state: "done" | "skipped" | "error";
  accepted: number;
  rejected: number;
  skipped: number;
  reasons: string[];
  message: string;
}

export interface RolloutSnapshot {
  file: string;
  user: string;
  ok: boolean;
  error?: string;
  schoolName?: string;
  schoolCode?: string;
  healthy?: boolean;
  counts?: Record<string, number>;
  unsynced?: number;
  stuck?: number;
  replay?: RolloutReplay;
}

export type RunStatus = "running" | "succeeded" | "warning" | "failed" | "lost";

export interface RolloutRun {
  id: string;
  linkCode: string;
  schoolCode: string;
  hostname: string;
  os: string;
  osVersion: string;
  arch: string;
  username: string;
  isAdmin: boolean;
  ip: string;
  scriptVersion: string;
  installDir: string;
  appVersionBefore: string;
  appVersionAfter: string;
  latestVersion: string;
  status: RunStatus;
  step: string;
  progress: number;
  message: string;
  startedAt: string;
  updatedAt: string;
  finishedAt: string | null;
  snapshots: RolloutSnapshot[];
}

export interface RolloutEvent {
  id: number;
  at: string;
  level: "info" | "ok" | "warn" | "error";
  step: string;
  message: string;
}

export interface RolloutAgent {
  machine_id: string;
  code: string;
  hostname: string;
  platform: string;
  version: string;
  status: "ok" | "updated" | "error" | string;
  message: string;
  ip: string;
  ts: string;
}

export interface RolloutOverview {
  base: string;
  links: RolloutLink[];
  runs: RolloutRun[];
  agents: RolloutAgent[];
}

export interface NewRolloutLink {
  label: string;
  schoolCode: string;
  expiresDays: number;
  sync: boolean;
  update: boolean;
  relaunch: boolean;
}

export async function rolloutOverview(): Promise<RolloutOverview> {
  return call<RolloutOverview>("/api/v1/admin/fleet?limit=150");
}

export async function createRolloutLink(body: NewRolloutLink, actor: string): Promise<RolloutLink> {
  return call<RolloutLink>("/api/v1/admin/fleet/links", { body, actor });
}

export async function revokeRolloutLink(code: string, actor: string): Promise<RolloutLink> {
  return call<RolloutLink>(`/api/v1/admin/fleet/links/${encodeURIComponent(code)}/revoke`, {
    method: "POST",
    actor,
  });
}

export async function rolloutRun(
  id: string,
  after = 0,
): Promise<RolloutRun & { events: RolloutEvent[] }> {
  return call(`/api/v1/admin/fleet/runs/${encodeURIComponent(id)}?after=${after}`);
}
