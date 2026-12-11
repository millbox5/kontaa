import { flag, parsePocketDate, text } from "@/lib/records";
import type { UnknownRecord } from "@/lib/pocketbase";
import type { OfficeSnapshot } from "@/lib/office-server";

const ACTIVE_WINDOW_MS = 30 * 60 * 1000;

export interface OfficeComputer {
  id: string;
  installId: string;
  label: string;
  appVersion: string;
  lastSeenAt: string;
  online: boolean;
}

export interface OfficePerson {
  id: string;
  name: string;
  email: string;
  role: string;
  accountStatus: string;
  enabled: boolean;
  online: boolean;
  computers: OfficeComputer[];
}

export interface OfficeSchool {
  id: string;
  code: string;
  name: string;
  people: OfficePerson[];
  unassignedComputers: OfficeComputer[];
}

function fresh(value: string, now: number): boolean {
  const at = parsePocketDate(value)?.getTime();
  return at !== undefined && at <= now && now - at < ACTIVE_WINDOW_MS;
}

function composite(school: string, install: string): string {
  return `${school}\u0000${install}`;
}

function schoolFor(
  id: string,
  schools: Map<string, OfficeSchool>,
): OfficeSchool {
  let school = schools.get(id);
  if (!school) {
    school = {
      id,
      code: "",
      name: id ? "Other school" : "No school",
      people: [],
      unassignedComputers: [],
    };
    schools.set(id, school);
  }
  return school;
}

export function buildOffice(
  schoolRecords: UnknownRecord[],
  userRecords: UnknownRecord[],
  sessionRecords: UnknownRecord[],
  deviceRecords: UnknownRecord[],
  now = Date.now(),
): OfficeSchool[] {
  const schools = new Map<string, OfficeSchool>();
  const people = new Map<string, OfficePerson>();
  const latestSessions = new Map<string, { record: UnknownRecord; live: boolean }>();

  for (const record of schoolRecords) {
    const id = text(record, "id");
    if (!id) continue;
    schools.set(id, {
      id,
      code: text(record, "code"),
      name: text(record, "name") || text(record, "code") || "Unnamed school",
      people: [],
      unassignedComputers: [],
    });
  }

  for (const record of userRecords) {
    const id = text(record, "id");
    if (!id) continue;
    const status = text(record, "status") || "active";
    const enabled = status.toLowerCase() === "active" &&
      (record.is_active === undefined || flag(record, "is_active"));
    const person: OfficePerson = {
      id,
      name: text(record, "full_name", "name", "username", "email") || "Unnamed user",
      email: text(record, "email"),
      role: text(record, "role"),
      accountStatus: enabled ? "enabled" : status.toLowerCase() === "active" ? "disabled" : status,
      enabled,
      online: false,
      computers: [],
    };
    people.set(id, person);
    schoolFor(text(record, "school"), schools).people.push(person);
  }

  for (const record of sessionRecords) {
    const school = text(record, "school");
    const install = text(record, "install_id");
    if (!install) continue;
    const key = composite(school, install);
    const existing = latestSessions.get(key)?.record;
    const started = parsePocketDate(text(record, "started_at"))?.getTime() ?? 0;
    const existingStarted = parsePocketDate(text(existing, "started_at"))?.getTime() ?? 0;
    if (!existing || started >= existingStarted) {
      latestSessions.set(key, {
        record,
        live: !text(record, "revoked_at") && fresh(text(record, "last_seen_at"), now),
      });
    }
  }

  const computers = new Map<string, OfficeComputer>();
  for (const record of deviceRecords) {
    const school = text(record, "school");
    const install = text(record, "install_id");
    if (!install) continue;
    const key = composite(school, install);
    const session = latestSessions.get(key);
    const seen = text(record, "last_seen_at");
    const sessionSeen = text(session?.record, "last_seen_at");
    const lastSeenAt =
      (parsePocketDate(seen)?.getTime() ?? 0) >= (parsePocketDate(sessionSeen)?.getTime() ?? 0)
        ? seen
        : sessionSeen;
    const computer: OfficeComputer = {
      id: text(record, "id") || key,
      installId: install,
      label: text(record, "device_label") || text(session?.record, "device_label") || "Unnamed computer",
      appVersion: text(record, "app_version") || text(session?.record, "app_version"),
      lastSeenAt,
      online: fresh(seen, now) || Boolean(session?.live),
    };
    computers.set(key, computer);
    const userId = text(session?.record, "user");
    const person = people.get(userId);
    if (person) {
      person.computers.push(computer);
      person.online ||= Boolean(session?.live);
    } else {
      schoolFor(school, schools).unassignedComputers.push(computer);
    }
  }

  for (const [key, session] of latestSessions) {
    const userId = text(session.record, "user");
    const person = people.get(userId);
    if (!person) continue;
    person.online ||= session.live;
    if (computers.has(key)) continue;
    const computer: OfficeComputer = {
      id: text(session.record, "id") || key,
      installId: text(session.record, "install_id"),
      label: text(session.record, "device_label") || "Signed-in computer",
      appVersion: text(session.record, "app_version"),
      lastSeenAt: text(session.record, "last_seen_at"),
      online: session.live,
    };
    person.computers.push(computer);
  }

  for (const school of schools.values()) {
    school.people.sort((a, b) => a.name.localeCompare(b.name));
  }
  return [...schools.values()].sort((a, b) => a.name.localeCompare(b.name));
}

export function buildOfficeSnapshot(snapshot: OfficeSnapshot, now = Date.now()): OfficeSchool[] {
  const schoolNames = new Map<string, string>();
  const installsByDevice = new Map<string, string>();
  const users = new Map<string, UnknownRecord>();

  for (const device of snapshot.devices) {
    if (device.schoolCode) schoolNames.set(device.schoolCode, device.schoolName);
    if (device.schoolCode && device.label && device.installId) {
      installsByDevice.set(composite(device.schoolCode, device.label), device.installId);
    }
  }

  for (const session of snapshot.sessions) {
    if (session.schoolCode) schoolNames.set(session.schoolCode, session.schoolName);
    const userId = session.userId || session.email || session.userName;
    if (userId) {
      const key = composite(session.schoolCode, userId);
      users.set(key, {
        id: userId,
        school: session.schoolCode,
        full_name: session.userName,
        email: session.email,
        role: session.role || "",
        status:
          session.deactivated && session.status === "active"
            ? "suspended"
            : session.status || "active",
        is_active: session.isActive !== false && !session.deactivated,
      });
    }
  }

  return buildOffice(
    [...schoolNames].map(([code, name]) => ({ id: code, code, name })),
    [...users.values()],
    snapshot.sessions.map((session) => ({
      id: session.id,
      school: session.schoolCode,
      user: session.userId || session.email || session.userName,
      install_id:
        session.installId ||
        installsByDevice.get(composite(session.schoolCode, session.device)) ||
        `session:${session.id}`,
      device_label: session.device,
      app_version: session.appVersion,
      started_at: session.startedAt,
      last_seen_at: session.lastSeenAt,
      revoked_at: session.live ? "" : "inactive",
    })),
    snapshot.devices.map((device) => ({
      id: device.id,
      school: device.schoolCode,
      install_id: device.installId,
      device_label: device.label,
      app_version: device.appVersion,
      last_seen_at: device.lastSeenAt,
    })),
    now,
  );
}
