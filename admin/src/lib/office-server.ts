import { call } from "@/lib/licence/server";

export interface OfficeDevice {
  id: string;
  schoolCode: string;
  schoolName: string;
  installId: string;
  machineId: string;
  label: string;
  appVersion: string;
  lastSeenAt: string;
  lastPullAt: string;
}

export interface OfficeSession {
  id: string;
  schoolCode: string;
  schoolName: string;
  userName: string;
  email: string;
  device: string;
  appVersion: string;
  startedAt: string;
  lastSeenAt: string;
  live: boolean;
  active: boolean;
}

export interface OfficeSnapshot {
  devices: OfficeDevice[];
  sessions: OfficeSession[];
  generatedAt: string;
}

export async function officeSnapshot(): Promise<OfficeSnapshot> {
  return call<OfficeSnapshot>("/api/v1/admin/office");
}
