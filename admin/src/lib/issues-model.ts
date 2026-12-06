/**
 * What is wrong for schools right now, and what one click would do about it.
 *
 * Nothing here talks to a server. The loader (`issues.ts`) gathers facts and
 * this module turns them into a short, prioritised list, so every rule can be
 * tested with plain objects.
 *
 * Two kinds of problem come out:
 *
 * - "reported": the licensing server refused a computer at check-in and wrote
 *   it down (inactive school, no free seat, removed computer…). These are what
 *   a school would otherwise have to phone about.
 * - "detected": the panel noticed it from state alone (a payment that arrived
 *   but did not switch the school on, a computer silent for weeks, a build that
 *   is behind). No app had to say anything.
 */

import { platformOf, type DevicePlatform } from "@/components/platform-icon";
import { parsePocketDate } from "@/lib/records";

export type IssueKind =
  | "inactive"
  | "seat_limit"
  | "device_revoked"
  | "no_school"
  | "school_missing"
  | "paid_not_active"
  | "payment_stuck"
  | "silent_computer"
  | "old_version";

export type Severity = "high" | "medium" | "low";

/** Every one-click action the board can offer. */
export type FixId =
  | "activate"
  | "addSeat"
  | "restoreDevices"
  | "freeSeats"
  | "dismiss"
  | "reopen";

export interface IssueDevice {
  label: string;
  platform: DevicePlatform;
  appVersion: string;
  installId: string;
  /** How many times this computer was refused (reported issues only). */
  attempts: number;
  lastSeen: string | null;
  /** PocketBase `licence_devices` id, when the panel can act on this computer. */
  deviceId: string;
}

export interface PanelIssue {
  id: string;
  kind: IssueKind;
  source: "reported" | "detected";
  severity: Severity;
  schoolId: string;
  schoolCode: string;
  schoolName: string;
  title: string;
  detail: string;
  devices: IssueDevice[];
  attempts: number;
  firstSeen: string | null;
  lastSeen: string | null;
  /** Ids of the recorded rows behind a reported issue. */
  recordedIds: number[];
  /** Computers a restore / free-seat fix would touch. */
  deviceIds: string[];
  fixes: FixId[];
  link: { href: string; label: string } | null;
}

// -------------------------------------------------------------------- facts

export interface SchoolFact {
  id: string;
  code: string;
  name: string;
  active: boolean;
  seats: number;
  plan: string;
}

export interface DeviceFact {
  id: string;
  schoolId: string;
  label: string;
  kind: string;
  status: string;
  appVersion: string;
  installId: string;
  lastSeenAt: string;
}

export interface PaymentFact {
  id: string;
  schoolCode: string;
  schoolName: string;
  status: string;
  amount: number;
  months: number;
  createdAt: string | null;
  paidAt: string | null;
  fulfilledAt: string | null;
}

/** One row of the licensing server's `support_issues`, as it sends it. */
export interface RecordedIssue {
  id: number;
  reason: string;
  schoolId: string;
  schoolCode: string;
  installId: string;
  machineId: string;
  deviceLabel: string;
  appVersion: string;
  kind: string;
  plan: string;
  seats: number;
  seatsUsed: number;
  message: string;
  occurrences: number;
  firstSeen: string | null;
  lastSeen: string | null;
}

export interface ReleaseFact {
  platform: string;
  version: string;
}

export interface IssueInput {
  now: number;
  schools: SchoolFact[];
  devices: DeviceFact[];
  payments: PaymentFact[];
  recorded: RecordedIssue[];
  /** The build each platform is offered. */
  releases: ReleaseFact[];
}

// ---------------------------------------------------------------- constants

const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;

/** The app turns read-only after this long without reaching the server. */
export const OFFLINE_LOCK_DAYS = 14;
/** Below this a quiet computer is just a school on holiday. */
const SILENT_AFTER_DAYS = 10;
/** Past this a computer is almost certainly retired and only holds a seat. */
const STALE_SEAT_DAYS = 45;
const PAYMENT_GRACE = 10 * MINUTE;
const PAYMENT_LOOKBACK = 7 * DAY;
const PENDING_AFTER = 20 * MINUTE;
const PENDING_UNTIL = 3 * DAY;
const VERSION_LOOKBACK = 30 * DAY;

const SEVERITY_ORDER: Record<Severity, number> = { high: 0, medium: 1, low: 2 };

/** Issues that deserve a badge: someone is stuck or money is involved. */
export function needsAttention(issue: PanelIssue): boolean {
  return issue.severity !== "low";
}

// ------------------------------------------------------------------ helpers

function at(value: string | null | undefined): number | null {
  if (!value) return null;
  const parsed = parsePocketDate(value);
  return parsed ? parsed.getTime() : null;
}

/** "1.7.0+3" and "v1.7" compare by their numeric parts; anything else is unknown. */
export function parseVersion(value: string): number[] | null {
  const core = value.trim().replace(/^v/i, "").split(/[+-]/)[0];
  if (!/^\d+(\.\d+)*$/.test(core)) return null;
  return core.split(".").map(Number);
}

/** Negative when `a` is older than `b`; null when either cannot be compared. */
export function compareVersions(a: string, b: string): number | null {
  const left = parseVersion(a);
  const right = parseVersion(b);
  if (!left || !right) return null;
  for (let i = 0; i < Math.max(left.length, right.length); i += 1) {
    const diff = (left[i] ?? 0) - (right[i] ?? 0);
    if (diff !== 0) return diff;
  }
  return 0;
}

export function daysSince(value: string | null | undefined, now: number): number | null {
  const time = at(value);
  return time === null ? null : Math.floor((now - time) / DAY);
}

/** "just now", "12 min ago", "3 h ago", "5 days ago". */
export function timeAgo(value: string | null | undefined, now: number): string {
  const time = at(value);
  if (time === null) return "—";
  const span = Math.max(0, now - time);
  if (span < MINUTE) return "just now";
  if (span < 60 * MINUTE) return `${Math.floor(span / MINUTE)} min ago`;
  if (span < DAY) return `${Math.floor(span / (60 * MINUTE))} h ago`;
  const days = Math.floor(span / DAY);
  return days === 1 ? "yesterday" : `${days} days ago`;
}

function newest(values: (string | null)[]): string | null {
  let best: string | null = null;
  let bestTime = -Infinity;
  for (const value of values) {
    const time = at(value);
    if (time !== null && time > bestTime) {
      best = value;
      bestTime = time;
    }
  }
  return best;
}

function oldest(values: (string | null)[]): string | null {
  let best: string | null = null;
  let bestTime = Infinity;
  for (const value of values) {
    const time = at(value);
    if (time !== null && time < bestTime) {
      best = value;
      bestTime = time;
    }
  }
  return best;
}

function plural(count: number, one: string, many = `${one}s`): string {
  return `${count} ${count === 1 ? one : many}`;
}

function platformFor(kind: string, label: string, version: string): DevicePlatform {
  if (kind === "phone") return "android";
  return platformOf("", label, version);
}

const money = new Intl.NumberFormat("en-RW");

// --------------------------------------------------------------- the rules

const REPORTED: Record<
  string,
  { severity: Severity; title: (n: number, group: RecordedIssue[]) => string; detail: string }
> = {
  inactive: {
    severity: "high",
    title: (n) => `${plural(n, "computer")} can't work: licence isn't active`,
    detail:
      "The school's licence is switched off, so every computer opens read-only. Activating it fixes all of them at their next check-in.",
  },
  seat_limit: {
    severity: "high",
    title: (_, group) => `No free seat (${group[0].seatsUsed} of ${group[0].seats} in use)`,
    detail:
      "A new computer tried to sign in but every seat is taken. Add a seat if the school paid for more, or free one that is no longer used.",
  },
  device_revoked: {
    severity: "medium",
    title: (n) => `${plural(n, "computer")} removed from the licence`,
    detail:
      "These computers were removed from the licence and are being refused. Restore them if the removal was a mistake.",
  },
  no_school: {
    severity: "medium",
    title: (n) => `${plural(n, "sign-in")} not linked to a school`,
    detail:
      "The account signs in but belongs to no school, so there is nothing to activate. Link the account to its school in Accounts.",
  },
  school_missing: {
    severity: "medium",
    title: () => "School record is missing",
    detail:
      "An account points at a school that no longer exists. The school may have been deleted or restored under another id.",
  },
};

function reportedIssues(input: IssueInput, schools: Map<string, SchoolFact>): PanelIssue[] {
  const byCode = new Map<string, SchoolFact>();
  for (const school of schools.values()) byCode.set(school.code.toLowerCase(), school);
  const devicesByInstall = new Map<string, DeviceFact>();
  for (const device of input.devices) {
    if (device.installId) devicesByInstall.set(`${device.schoolId}|${device.installId}`, device);
  }

  const groups = new Map<string, RecordedIssue[]>();
  for (const row of input.recorded) {
    if (!REPORTED[row.reason]) continue;
    const key = `${row.schoolCode.toLowerCase()}|${row.reason}`;
    groups.set(key, [...(groups.get(key) ?? []), row]);
  }

  const issues: PanelIssue[] = [];
  for (const [key, rows] of groups) {
    const reason = rows[0].reason;
    const rule = REPORTED[reason];
    const school =
      byCode.get(rows[0].schoolCode.toLowerCase()) ??
      (rows[0].schoolId ? schools.get(rows[0].schoolId) : undefined);

    const devices: IssueDevice[] = rows
      .map((row) => {
        const known = school ? devicesByInstall.get(`${school.id}|${row.installId}`) : undefined;
        return {
          label: row.deviceLabel || row.machineId || "Unnamed computer",
          platform: platformFor(row.kind, row.deviceLabel, row.appVersion),
          appVersion: row.appVersion,
          installId: row.installId,
          attempts: row.occurrences,
          lastSeen: row.lastSeen,
          deviceId: known?.id ?? "",
        };
      })
      .sort((a, b) => (at(b.lastSeen) ?? 0) - (at(a.lastSeen) ?? 0));

    const fixes: FixId[] = [];
    let link: PanelIssue["link"] = null;
    const deviceIds = devices.map((d) => d.deviceId).filter(Boolean);

    if (school) {
      if (reason === "inactive" && !school.active) fixes.push("activate");
      if (reason === "seat_limit" && school.active) fixes.push("addSeat");
      if (reason === "device_revoked" && deviceIds.length) fixes.push("restoreDevices");
      if (reason === "seat_limit") link = { href: "/schools", label: "See computers" };
    }
    if (reason === "no_school") {
      link = {
        href: school ? `/accounts?school=${encodeURIComponent(school.id)}` : "/accounts",
        label: "Open accounts",
      };
    }
    if (reason === "school_missing") link = { href: "/schools", label: "Open schools" };
    fixes.push("dismiss");

    issues.push({
      id: `reported:${key}`,
      kind: reason as IssueKind,
      source: "reported",
      severity: rule.severity,
      schoolId: school?.id ?? rows[0].schoolId,
      schoolCode: school?.code ?? rows[0].schoolCode,
      schoolName: school?.name ?? "",
      title: rule.title(rows.length, rows),
      detail: rule.detail,
      devices,
      attempts: rows.reduce((sum, row) => sum + row.occurrences, 0),
      firstSeen: oldest(rows.map((row) => row.firstSeen)),
      lastSeen: newest(rows.map((row) => row.lastSeen)),
      recordedIds: rows.map((row) => row.id),
      deviceIds,
      fixes,
      link,
    });
  }
  return issues;
}

function paymentIssues(input: IssueInput, byCode: Map<string, SchoolFact>): PanelIssue[] {
  const issues: PanelIssue[] = [];
  const seenSchools = new Set<string>();

  const paid = input.payments
    .filter((p) => p.status === "paid")
    .sort((a, b) => (at(b.paidAt) ?? 0) - (at(a.paidAt) ?? 0));
  for (const payment of paid) {
    const paidAt = at(payment.paidAt);
    if (paidAt === null || input.now - paidAt < PAYMENT_GRACE) continue;
    if (input.now - paidAt > PAYMENT_LOOKBACK) continue;
    const code = payment.schoolCode.toLowerCase();
    if (seenSchools.has(code)) continue;
    const school = byCode.get(code);
    const stillOff = school ? !school.active : false;
    if (!stillOff && payment.fulfilledAt) continue;
    seenSchools.add(code);

    const what = `${money.format(payment.amount)} RWF for ${plural(payment.months, "month")}`;
    issues.push({
      id: `detected:paid_not_active:${code}`,
      kind: "paid_not_active",
      source: "detected",
      severity: "high",
      schoolId: school?.id ?? "",
      schoolCode: school?.code ?? payment.schoolCode,
      schoolName: school?.name || payment.schoolName,
      title: stillOff ? "Paid, but the licence is still off" : "Paid, but the licence was not issued",
      detail: `${what} arrived ${timeAgo(payment.paidAt, input.now)}. ${
        stillOff
          ? "The school was not switched on, so its computers are still read-only."
          : "The licensing server has not finished fulfilling it; check Payments."
      }`,
      devices: [],
      attempts: 0,
      firstSeen: payment.paidAt,
      lastSeen: payment.paidAt,
      recordedIds: [],
      deviceIds: [],
      fixes: school && stillOff ? ["activate"] : [],
      link: { href: "/payments", label: "Open payment" },
    });
  }

  for (const payment of input.payments) {
    if (payment.status !== "pending") continue;
    const created = at(payment.createdAt);
    if (created === null) continue;
    const age = input.now - created;
    if (age < PENDING_AFTER || age > PENDING_UNTIL) continue;
    const school = byCode.get(payment.schoolCode.toLowerCase());
    issues.push({
      id: `detected:payment_stuck:${payment.id}`,
      kind: "payment_stuck",
      source: "detected",
      severity: "medium",
      schoolId: school?.id ?? "",
      schoolCode: school?.code ?? payment.schoolCode,
      schoolName: school?.name || payment.schoolName,
      title: "Payment waiting for confirmation",
      detail: `${money.format(payment.amount)} RWF was requested ${timeAgo(payment.createdAt, input.now)} and has not been confirmed. If the school says it paid, check the statement and mark it paid.`,
      devices: [],
      attempts: 0,
      firstSeen: payment.createdAt,
      lastSeen: payment.createdAt,
      recordedIds: [],
      deviceIds: [],
      fixes: [],
      link: { href: "/payments", label: "Open payment" },
    });
  }
  return issues;
}

function silentIssues(input: IssueInput, schools: Map<string, SchoolFact>): PanelIssue[] {
  const issues: PanelIssue[] = [];
  const bySchool = new Map<string, DeviceFact[]>();
  for (const device of input.devices) {
    if (device.status !== "active" || device.kind === "phone") continue;
    const school = schools.get(device.schoolId);
    if (!school?.active) continue;
    const quiet = daysSince(device.lastSeenAt, input.now);
    if (quiet === null || quiet < SILENT_AFTER_DAYS) continue;
    bySchool.set(school.id, [...(bySchool.get(school.id) ?? []), device]);
  }

  for (const [schoolId, devices] of bySchool) {
    const school = schools.get(schoolId)!;
    const days = devices.map((d) => daysSince(d.lastSeenAt, input.now) ?? 0);
    const longest = Math.max(...days);
    const stale = devices.filter((d) => (daysSince(d.lastSeenAt, input.now) ?? 0) >= STALE_SEAT_DAYS);
    issues.push({
      id: `detected:silent_computer:${school.code.toLowerCase()}`,
      kind: "silent_computer",
      source: "detected",
      severity: "low",
      schoolId: school.id,
      schoolCode: school.code,
      schoolName: school.name,
      title: `${plural(devices.length, "computer")} silent for ${longest}+ days`,
      detail:
        longest >= OFFLINE_LOCK_DAYS
          ? `Past ${OFFLINE_LOCK_DAYS} days offline the app is read-only until it reaches the internet once. Often just a school holiday; computers unused for ${STALE_SEAT_DAYS}+ days only hold a seat.`
          : `The app warns from day 7 and locks after ${OFFLINE_LOCK_DAYS} days without internet. Often just a school holiday.`,
      devices: devices.map((d) => ({
        label: d.label || "Unnamed computer",
        platform: platformFor(d.kind, d.label, d.appVersion),
        appVersion: d.appVersion,
        installId: d.installId,
        attempts: 0,
        lastSeen: d.lastSeenAt,
        deviceId: d.id,
      })),
      attempts: 0,
      firstSeen: null,
      lastSeen: newest(devices.map((d) => d.lastSeenAt)),
      recordedIds: [],
      deviceIds: stale.map((d) => d.id),
      fixes: stale.length ? ["freeSeats"] : [],
      link: null,
    });
  }
  return issues;
}

function versionIssues(input: IssueInput, schools: Map<string, SchoolFact>): PanelIssue[] {
  const latest = new Map<string, string>();
  for (const release of input.releases) {
    const current = latest.get(release.platform);
    if (!current || (compareVersions(release.version, current) ?? 0) > 0) {
      latest.set(release.platform, release.version);
    }
  }
  if (latest.size === 0) return [];

  const behind = new Map<string, { device: DeviceFact; platform: DevicePlatform; latest: string }[]>();
  for (const device of input.devices) {
    if (device.status !== "active") continue;
    const school = schools.get(device.schoolId);
    if (!school) continue;
    const seen = at(device.lastSeenAt);
    if (seen === null || input.now - seen > VERSION_LOOKBACK) continue;
    const platform = platformFor(device.kind, device.label, device.appVersion);
    const target = latest.get(platform);
    if (!target) continue;
    const order = compareVersions(device.appVersion, target);
    if (order === null || order >= 0) continue;
    behind.set(school.id, [...(behind.get(school.id) ?? []), { device, platform, latest: target }]);
  }

  const issues: PanelIssue[] = [];
  for (const [schoolId, list] of behind) {
    const school = schools.get(schoolId)!;
    issues.push({
      id: `detected:old_version:${school.code.toLowerCase()}`,
      kind: "old_version",
      source: "detected",
      severity: "low",
      schoolId: school.id,
      schoolCode: school.code,
      schoolName: school.name,
      title: `${plural(list.length, "computer")} on an old version`,
      detail:
        "Older builds miss fixes. The app updates itself at start-up unless updates are switched off in its Settings; ask them to restart it.",
      devices: list.map(({ device, platform }) => ({
        label: device.label || "Unnamed computer",
        platform,
        appVersion: `${device.appVersion} → ${list[0].latest}`,
        installId: device.installId,
        attempts: 0,
        lastSeen: device.lastSeenAt,
        deviceId: device.id,
      })),
      attempts: 0,
      firstSeen: null,
      lastSeen: newest(list.map(({ device }) => device.lastSeenAt)),
      recordedIds: [],
      deviceIds: [],
      fixes: [],
      link: null,
    });
  }
  return issues;
}

/** Every current problem, most urgent first. */
export function deriveIssues(input: IssueInput): PanelIssue[] {
  const schools = new Map(input.schools.map((school) => [school.id, school]));
  const byCode = new Map(input.schools.map((school) => [school.code.toLowerCase(), school]));

  const all = [
    ...reportedIssues(input, schools),
    ...paymentIssues(input, byCode),
    ...silentIssues(input, schools),
    ...versionIssues(input, schools),
  ];

  return all.sort(
    (a, b) =>
      SEVERITY_ORDER[a.severity] - SEVERITY_ORDER[b.severity] ||
      (at(b.lastSeen) ?? 0) - (at(a.lastSeen) ?? 0) ||
      a.id.localeCompare(b.id),
  );
}

/** What the board's filter chips group by. */
export type IssueCategory = "activation" | "seats" | "payments" | "computers";

export function categoryOf(kind: IssueKind): IssueCategory {
  switch (kind) {
    case "inactive":
    case "no_school":
    case "school_missing":
      return "activation";
    case "seat_limit":
      return "seats";
    case "paid_not_active":
    case "payment_stuck":
      return "payments";
    default:
      return "computers";
  }
}
