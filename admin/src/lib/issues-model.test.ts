import { describe, expect, it } from "vitest";

import {
  categoryOf,
  compareVersions,
  deriveIssues,
  needsAttention,
  parseVersion,
  timeAgo,
  type DeviceFact,
  type IssueInput,
  type PaymentFact,
  type RecordedIssue,
  type SchoolFact,
} from "./issues-model";

const NOW = Date.parse("2026-12-06T12:00:00Z");
const ago = (ms: number) => new Date(NOW - ms).toISOString().replace(/\.\d{3}Z$/, "Z");
const MIN = 60_000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

const school = (over: Partial<SchoolFact> = {}): SchoolFact => ({
  id: "s1",
  code: "RW-001",
  name: "GS Kigarama",
  active: false,
  seats: 2,
  plan: "standard",
  ...over,
});

const device = (over: Partial<DeviceFact> = {}): DeviceFact => ({
  id: "d1",
  schoolId: "s1",
  label: "DESKTOP-BUREAU",
  kind: "computer",
  status: "active",
  appVersion: "1.7.0",
  installId: "inst-1",
  lastSeenAt: ago(HOUR),
  ...over,
});

const recorded = (over: Partial<RecordedIssue> = {}): RecordedIssue => ({
  id: 1,
  reason: "inactive",
  schoolId: "s1",
  schoolCode: "RW-001",
  installId: "inst-1",
  machineId: "m1",
  deviceLabel: "DESKTOP-BUREAU",
  appVersion: "1.7.0",
  kind: "computer",
  plan: "standard",
  seats: 2,
  seatsUsed: 0,
  message: "",
  occurrences: 3,
  firstSeen: ago(2 * HOUR),
  lastSeen: ago(5 * MIN),
  ...over,
});

const payment = (over: Partial<PaymentFact> = {}): PaymentFact => ({
  id: "p1",
  schoolCode: "RW-001",
  schoolName: "GS Kigarama",
  status: "paid",
  amount: 60000,
  months: 1,
  createdAt: ago(2 * HOUR),
  paidAt: ago(HOUR),
  fulfilledAt: ago(HOUR),
  ...over,
});

const input = (over: Partial<IssueInput> = {}): IssueInput => ({
  now: NOW,
  schools: [school()],
  devices: [],
  payments: [],
  recorded: [],
  releases: [],
  ...over,
});

describe("refusals the licensing server recorded", () => {
  it("groups a school's inactive computers into one issue that activation fixes", () => {
    const issues = deriveIssues(
      input({
        recorded: [
          recorded({ id: 1, installId: "a", deviceLabel: "DESKTOP-A", lastSeen: ago(10 * MIN) }),
          recorded({ id: 2, installId: "b", deviceLabel: "LAPTOP-B", lastSeen: ago(MIN), occurrences: 5 }),
          recorded({ id: 3, installId: "c", deviceLabel: "localhost", kind: "phone", occurrences: 1 }),
        ],
      }),
    );

    expect(issues).toHaveLength(1);
    const [issue] = issues;
    expect(issue.kind).toBe("inactive");
    expect(issue.source).toBe("reported");
    expect(issue.severity).toBe("high");
    expect(issue.schoolName).toBe("GS Kigarama");
    expect(issue.title).toContain("3 computers");
    expect(issue.attempts).toBe(9);
    expect(issue.recordedIds).toEqual([1, 2, 3]);
    expect(issue.devices.map((d) => d.label)).toEqual(["LAPTOP-B", "localhost", "DESKTOP-A"]);
    expect(issue.devices[1].platform).toBe("android");
    expect(issue.fixes).toEqual(["activate", "dismiss"]);
  });

  it("does not offer activation for a school that has since been switched on", () => {
    const [issue] = deriveIssues(
      input({ schools: [school({ active: true })], recorded: [recorded()] }),
    );
    expect(issue.fixes).toEqual(["dismiss"]);
  });

  it("offers a seat only for a school that is on", () => {
    const row = recorded({ reason: "seat_limit", seats: 2, seatsUsed: 2 });
    const [on] = deriveIssues(input({ schools: [school({ active: true })], recorded: [row] }));
    const [off] = deriveIssues(input({ schools: [school({ active: false })], recorded: [row] }));

    expect(on.fixes).toEqual(["addSeat", "dismiss"]);
    expect(on.title).toBe("No free seat (2 of 2 in use)");
    expect(off.fixes).toEqual(["dismiss"]);
  });

  it("restores only computers the panel can find on the school", () => {
    const row = recorded({ reason: "device_revoked", installId: "inst-1" });
    const [found] = deriveIssues(
      input({
        schools: [school({ active: true })],
        devices: [device({ id: "pb-device-9", status: "revoked", installId: "inst-1" })],
        recorded: [row],
      }),
    );
    const [missing] = deriveIssues(input({ schools: [school({ active: true })], recorded: [row] }));

    expect(found.fixes).toEqual(["restoreDevices", "dismiss"]);
    expect(found.deviceIds).toEqual(["pb-device-9"]);
    expect(missing.fixes).toEqual(["dismiss"]);
  });

  it("points an unlinked account at the school's accounts", () => {
    const [linked] = deriveIssues(input({ recorded: [recorded({ reason: "no_school" })] }));
    const [unknown] = deriveIssues(
      input({ recorded: [recorded({ reason: "no_school", schoolCode: "ZZ-999", schoolId: "" })] }),
    );

    expect(linked.link).toEqual({ href: "/accounts?school=s1", label: "Open accounts" });
    expect(unknown.link?.href).toBe("/accounts");
    expect(unknown.fixes).toEqual(["dismiss"]);
  });

  it("still shows a refusal from a school code the panel does not know", () => {
    const [issue] = deriveIssues(
      input({ recorded: [recorded({ schoolCode: "XX-404", schoolId: "" })] }),
    );
    expect(issue.schoolCode).toBe("XX-404");
    expect(issue.schoolName).toBe("");
    expect(issue.fixes).toEqual(["dismiss"]);
  });

  it("matches the school code without caring about case", () => {
    const [issue] = deriveIssues(input({ recorded: [recorded({ schoolCode: "rw-001", schoolId: "" })] }));
    expect(issue.schoolId).toBe("s1");
    expect(issue.fixes).toContain("activate");
  });

  it("ignores reasons it does not know", () => {
    expect(deriveIssues(input({ recorded: [recorded({ reason: "something_new" })] }))).toEqual([]);
  });
});

describe("payments", () => {
  it("flags a payment that arrived while the school stayed off", () => {
    const [issue] = deriveIssues(input({ payments: [payment()] }));

    expect(issue.kind).toBe("paid_not_active");
    expect(issue.severity).toBe("high");
    expect(issue.title).toBe("Paid, but the licence is still off");
    expect(issue.detail).toContain("60,000 RWF for 1 month");
    expect(issue.fixes).toEqual(["activate"]);
    expect(issue.link?.href).toBe("/payments");
  });

  it("flags a payment the server never fulfilled even though the school is on", () => {
    const [issue] = deriveIssues(
      input({ schools: [school({ active: true })], payments: [payment({ fulfilledAt: null })] }),
    );
    expect(issue.title).toBe("Paid, but the licence was not issued");
    expect(issue.fixes).toEqual([]);
  });

  it("leaves a settled payment, a fresh one and an old one alone", () => {
    expect(
      deriveIssues(input({ schools: [school({ active: true })], payments: [payment()] })),
    ).toEqual([]);
    expect(deriveIssues(input({ payments: [payment({ paidAt: ago(2 * MIN) })] }))).toEqual([]);
    expect(deriveIssues(input({ payments: [payment({ paidAt: ago(9 * DAY) })] }))).toEqual([]);
  });

  it("reports one issue per school even with several payments", () => {
    const issues = deriveIssues(
      input({ payments: [payment({ id: "a" }), payment({ id: "b", paidAt: ago(3 * HOUR) })] }),
    );
    expect(issues).toHaveLength(1);
  });

  it("flags a payment that has waited a while but not forever", () => {
    const stuck = deriveIssues(
      input({ payments: [payment({ status: "pending", createdAt: ago(40 * MIN), paidAt: null, fulfilledAt: null })] }),
    );
    const fresh = deriveIssues(
      input({ payments: [payment({ status: "pending", createdAt: ago(5 * MIN), paidAt: null, fulfilledAt: null })] }),
    );
    const abandoned = deriveIssues(
      input({ payments: [payment({ status: "pending", createdAt: ago(4 * DAY), paidAt: null, fulfilledAt: null })] }),
    );

    expect(stuck.map((i) => i.kind)).toEqual(["payment_stuck"]);
    expect(stuck[0].severity).toBe("medium");
    expect(fresh).toEqual([]);
    expect(abandoned).toEqual([]);
  });
});

describe("silent computers", () => {
  const on = school({ active: true });

  it("flags computers quiet for ten days, never phones, removed ones or off schools", () => {
    const issues = deriveIssues(
      input({
        schools: [on, school({ id: "s2", code: "RW-002", name: "Off School", active: false })],
        devices: [
          device({ id: "quiet", lastSeenAt: ago(12 * DAY) }),
          device({ id: "recent", lastSeenAt: ago(3 * DAY) }),
          device({ id: "phone", kind: "phone", lastSeenAt: ago(40 * DAY) }),
          device({ id: "gone", status: "revoked", lastSeenAt: ago(40 * DAY) }),
          device({ id: "off", schoolId: "s2", lastSeenAt: ago(40 * DAY) }),
        ],
      }),
    );

    expect(issues).toHaveLength(1);
    expect(issues[0].kind).toBe("silent_computer");
    expect(issues[0].severity).toBe("low");
    expect(issues[0].devices.map((d) => d.deviceId)).toEqual(["quiet"]);
    expect(issues[0].title).toBe("1 computer silent for 12+ days");
    expect(issues[0].fixes).toEqual([]);
  });

  it("offers to free the seats of computers unused for 45 days or more", () => {
    const [issue] = deriveIssues(
      input({
        schools: [on],
        devices: [
          device({ id: "retired", lastSeenAt: ago(60 * DAY) }),
          device({ id: "holiday", lastSeenAt: ago(20 * DAY), installId: "inst-2" }),
        ],
      }),
    );

    expect(issue.deviceIds).toEqual(["retired"]);
    expect(issue.fixes).toEqual(["freeSeats"]);
  });
});

describe("old versions", () => {
  const releases = [
    { platform: "windows", version: "1.7.2" },
    { platform: "windows", version: "1.6.0" },
    { platform: "android", version: "1.7.2" },
  ];

  it("flags computers behind the offered build of their own platform", () => {
    const [issue] = deriveIssues(
      input({
        schools: [school({ active: true })],
        releases,
        devices: [
          device({ id: "old", label: "DESKTOP-OLD", appVersion: "1.5.0" }),
          device({ id: "new", label: "DESKTOP-NEW", appVersion: "1.7.2", installId: "i2" }),
          device({ id: "phone", kind: "phone", label: "localhost", appVersion: "1.6.9", installId: "i3" }),
        ],
      }),
    );

    expect(issue.kind).toBe("old_version");
    expect(issue.title).toBe("2 computers on an old version");
    expect(issue.devices.map((d) => d.appVersion).sort()).toEqual(["1.5.0 → 1.7.2", "1.6.9 → 1.7.2"]);
  });

  it("says nothing without releases, or for versions it cannot read", () => {
    const devices = [device({ appVersion: "1.5.0" })];
    expect(deriveIssues(input({ schools: [school({ active: true })], devices }))).toEqual([]);
    expect(
      deriveIssues(
        input({ schools: [school({ active: true })], releases, devices: [device({ appVersion: "dev-build" })] }),
      ),
    ).toEqual([]);
  });

  it("ignores computers that have not been seen for a month", () => {
    const kinds = deriveIssues(
      input({
        schools: [school({ active: true })],
        releases,
        devices: [device({ appVersion: "1.5.0", lastSeenAt: ago(45 * DAY) })],
      }),
    ).map((issue) => issue.kind);

    expect(kinds).toEqual(["silent_computer"]);
  });
});

describe("ordering and badges", () => {
  it("lists the most urgent first, and badges only what blocks someone", () => {
    const issues = deriveIssues(
      input({
        schools: [school({ active: true })],
        releases: [{ platform: "windows", version: "1.7.2" }],
        devices: [device({ appVersion: "1.5.0" })],
        recorded: [
          recorded({ id: 1, reason: "device_revoked", lastSeen: ago(MIN) }),
          recorded({ id: 2, reason: "seat_limit", lastSeen: ago(HOUR), seats: 1, seatsUsed: 1 }),
        ],
      }),
    );

    expect(issues.map((i) => i.kind)).toEqual(["seat_limit", "device_revoked", "old_version"]);
    expect(issues.filter(needsAttention).map((i) => i.kind)).toEqual(["seat_limit", "device_revoked"]);
  });

  it("files each kind under a filter chip", () => {
    expect(categoryOf("inactive")).toBe("activation");
    expect(categoryOf("seat_limit")).toBe("seats");
    expect(categoryOf("paid_not_active")).toBe("payments");
    expect(categoryOf("old_version")).toBe("computers");
  });
});

describe("small helpers", () => {
  it("reads versions and orders them", () => {
    expect(parseVersion("v1.7.0+3")).toEqual([1, 7, 0]);
    expect(parseVersion("1.7.0-beta")).toEqual([1, 7, 0]);
    expect(parseVersion("dev")).toBeNull();
    expect(compareVersions("1.5.0", "1.7.2")).toBeLessThan(0);
    expect(compareVersions("1.10.0", "1.9.9")).toBeGreaterThan(0);
    expect(compareVersions("1.7", "1.7.0")).toBe(0);
    expect(compareVersions("x", "1.0.0")).toBeNull();
  });

  it("says how long ago in words", () => {
    expect(timeAgo(ago(10 * 1000), NOW)).toBe("just now");
    expect(timeAgo(ago(12 * MIN), NOW)).toBe("12 min ago");
    expect(timeAgo(ago(3 * HOUR), NOW)).toBe("3 h ago");
    expect(timeAgo(ago(30 * HOUR), NOW)).toBe("yesterday");
    expect(timeAgo(ago(5 * DAY), NOW)).toBe("5 days ago");
    expect(timeAgo(null, NOW)).toBe("—");
  });
});
