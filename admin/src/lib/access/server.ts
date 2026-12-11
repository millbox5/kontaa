/**
 * Who may use the app, as the Kontaa server (the one the app signs in and
 * syncs against) sees it.
 *
 * Pausing a school or deactivating an account here is what the app obeys: its
 * next check (within two minutes when online) puts up a full-screen lock, and
 * every sync is refused until the switch is flipped back.
 */

import { call } from "@/lib/licence/server";

export interface AccessSchool {
  code: string;
  name: string;
  createdAt: string | null;
  deactivated: boolean;
  deactivatedAt: string | null;
  users: number;
  activeUsers: number;
  lastLoginAt: string | null;
  profile?: Record<string, unknown>;
}

export interface AccessUser {
  id: string;
  email: string;
  username: string;
  fullName: string;
  role: string;
  school: string;
  schoolName: string;
  status: string;
  isActive: boolean;
  deactivated: boolean;
  deactivatedAt: string | null;
  schoolDeactivated: boolean;
  lastLoginAt: string | null;
}

export async function accessSchools(): Promise<AccessSchool[]> {
  return (await call<{ schools: AccessSchool[] }>("/api/v1/admin/schools")).schools;
}

export async function accessUsers(filter: { school?: string; q?: string } = {}): Promise<AccessUser[]> {
  const params = new URLSearchParams();
  if (filter.school) params.set("school", filter.school);
  if (filter.q) params.set("q", filter.q);
  const query = params.toString();
  return (await call<{ users: AccessUser[] }>(`/api/v1/admin/users${query ? `?${query}` : ""}`)).users;
}

export async function setSchoolAccess(code: string, active: boolean, actor: string): Promise<unknown> {
  return call(`/api/v1/admin/schools/${encodeURIComponent(code)}/${active ? "activate" : "deactivate"}`, {
    method: "POST",
    actor,
  });
}

export async function setUserAccess(id: string, active: boolean, actor: string): Promise<unknown> {
  return call(`/api/v1/admin/users/${encodeURIComponent(id)}/${active ? "activate" : "deactivate"}`, {
    method: "POST",
    actor,
  });
}
