import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: { path: string; init: { body?: unknown; actor?: string } | undefined }[] = [];
const audit: Record<string, unknown>[] = [];
let failClose = false;
let plans: Record<string, unknown>[] = [];

vi.mock("@/lib/licence/server", () => ({
  call: vi.fn(async (path: string, init?: { body?: unknown; actor?: string }) => {
    calls.push({ path, init });
    if (failClose && path.endsWith("/resolve-school")) throw new Error("licensing server down");
    return { closed: 1 };
  }),
}));
vi.mock("@/lib/payments/server", () => ({ listPlans: vi.fn(async () => plans) }));
vi.mock("@/lib/registry", () => ({
  logAction: vi.fn(async (_pb: unknown, entry: Record<string, unknown>) => {
    audit.push(entry);
  }),
}));

import { Forbidden } from "./auth";
import { parseFixRequest, runFix, type FixRequest } from "./issue-fixes";

type Row = Record<string, unknown> & { id: string };

function fakePb(schools: Row[], devices: Row[]) {
  const table = (name: string) => (name === "schools" ? schools : devices);
  return {
    send: async () => {
      throw new Error("schema is not part of this test");
    },
    collection: (name: string) => ({
      getOne: async (id: string) => {
        const row = table(name).find((r) => r.id === id);
        if (!row) throw Object.assign(new Error("The requested resource wasn't found."), { status: 404 });
        return { ...row };
      },
      update: async (id: string, body: Record<string, unknown>) => {
        const row = table(name).find((r) => r.id === id)!;
        Object.assign(row, body);
        return { ...row };
      },
      getList: async (_page: number, _per: number, options?: { filter?: string }) => {
        const wanted = /school = '([^']*)'/.exec(options?.filter ?? "")?.[1];
        const items = table(name).filter((r) => !wanted || r.school === wanted);
        return { items: items.map((r) => ({ ...r })), totalItems: items.length };
      },
    }),
  } as never;
}

const school = (over: Partial<Row> = {}): Row => ({
  id: "s1",
  code: "RW-001",
  name: "GS Kigarama",
  licence_active: false,
  licence_seats: 0,
  licence_plan: "",
  ...over,
});

const device = (over: Partial<Row> = {}): Row => ({
  id: "d1",
  school: "s1",
  kind: "computer",
  status: "revoked",
  ...over,
});

const request = (over: Partial<FixRequest>): FixRequest => ({
  fix: "activate",
  schoolId: "s1",
  deviceIds: [],
  recordedIds: [],
  ...over,
});

beforeEach(() => {
  calls.length = 0;
  audit.length = 0;
  failClose = false;
  process.env.LICENCE_SERVER_URL = "http://licence.test";
  plans = [
    { code: "standard", name: "Standard", seats: 3, active: true, isDefault: true },
    { code: "premium", name: "Premium", seats: 10, active: true, isDefault: false },
  ];
});

describe("activate", () => {
  it("switches a new school on with the default plan and its seats", async () => {
    const rows = [school()];

    const result = await runFix(fakePb(rows, []), "ops@x.rw", request({ fix: "activate" }));

    expect(rows[0]).toMatchObject({ licence_active: true, licence_seats: 3, licence_plan: "standard" });
    expect(result.message).toContain("Activated GS Kigarama on standard with 3 seats");
    expect(audit).toEqual([
      expect.objectContaining({ actor: "ops@x.rw", action: "licence.activate", school: "RW-001" }),
    ]);
  });

  it("closes the school's reported problems straight away, as the operator", async () => {
    await runFix(fakePb([school()], []), "ops@x.rw", request({ fix: "activate" }));

    const close = calls.find((c) => c.path === "/api/v1/admin/support-issues/resolve-school");
    expect(close?.init?.actor).toBe("ops@x.rw");
    expect(close?.init?.body).toMatchObject({ schoolCode: "RW-001", reasons: ["inactive"] });
  });

  it("keeps the plan and seats a school already has", async () => {
    const rows = [school({ licence_plan: "premium", licence_seats: 12 })];

    await runFix(fakePb(rows, []), "ops", request({ fix: "activate" }));

    expect(rows[0]).toMatchObject({ licence_active: true, licence_seats: 12, licence_plan: "premium" });
  });

  it("falls back to the default plan when the school's own is no longer offered", async () => {
    const rows = [school({ licence_plan: "retired", licence_seats: 2 })];

    await runFix(fakePb(rows, []), "ops", request({ fix: "activate" }));

    expect(rows[0]).toMatchObject({ licence_plan: "standard", licence_seats: 3 });
  });

  it("works without the licensing server, on the built-in tiers", async () => {
    delete process.env.LICENCE_SERVER_URL;
    const rows = [school()];

    await runFix(fakePb(rows, []), "ops", request({ fix: "activate" }));

    expect(rows[0]).toMatchObject({ licence_active: true, licence_seats: 1, licence_plan: "standard" });
    expect(calls).toEqual([]);
  });

  it("does nothing to a school that is already on", async () => {
    const rows = [school({ licence_active: true, licence_seats: 4, licence_plan: "premium" })];

    const result = await runFix(fakePb(rows, []), "ops", request({ fix: "activate" }));

    expect(result.message).toBe("GS Kigarama is already active.");
    expect(rows[0]).toMatchObject({ licence_seats: 4, licence_plan: "premium" });
    expect(audit).toEqual([]);
  });

  it("still succeeds when the licensing server cannot close the reports", async () => {
    failClose = true;
    const rows = [school()];

    const result = await runFix(fakePb(rows, []), "ops", request({ fix: "activate" }));

    expect(rows[0].licence_active).toBe(true);
    expect(result.message).toContain("Activated");
  });

  it("says so when the school is gone", async () => {
    await expect(runFix(fakePb([], []), "ops", request({ schoolId: "nope" }))).rejects.toMatchObject({
      status: 404,
    });
  });
});

describe("addSeat", () => {
  it("adds exactly one seat to a school that is on", async () => {
    const rows = [school({ licence_active: true, licence_seats: 2, licence_plan: "standard" })];

    const result = await runFix(fakePb(rows, []), "ops", request({ fix: "addSeat" }));

    expect(rows[0]).toMatchObject({ licence_seats: 3, licence_active: true });
    expect(result.message).toContain("now has 3 seats");
    expect(audit[0]).toMatchObject({ action: "licence.seat.add", note: expect.stringContaining("2 → 3") });
    expect(calls[0].init?.body).toMatchObject({ reasons: ["seat_limit"] });
  });

  it("refuses to add a seat to a school that is switched off", async () => {
    const rows = [school({ licence_active: false, licence_seats: 2 })];

    await expect(runFix(fakePb(rows, []), "ops", request({ fix: "addSeat" }))).rejects.toMatchObject({
      status: 409,
    });
    expect(rows[0].licence_seats).toBe(2);
  });

  it("stops at the seat ceiling", async () => {
    const rows = [school({ licence_active: true, licence_seats: 500, licence_plan: "standard" })];

    await expect(runFix(fakePb(rows, []), "ops", request({ fix: "addSeat" }))).rejects.toMatchObject({
      status: 409,
    });
  });
});

describe("restoreDevices and freeSeats", () => {
  it("puts removed computers back and reports an over-full licence", async () => {
    const rows = [school({ licence_active: true, licence_seats: 1, licence_plan: "standard" })];
    const devices = [device({ id: "d1" }), device({ id: "d2", status: "active" })];

    const result = await runFix(
      fakePb(rows, devices),
      "ops",
      request({ fix: "restoreDevices", deviceIds: ["d1"] }),
    );

    expect(devices[0].status).toBe("active");
    expect(result.message).toContain("Restored 1 computer");
    expect(result.message).toContain("2 of 1 seats");
    expect(calls[0].init?.body).toMatchObject({ reasons: ["device_revoked"] });
  });

  it("will not touch a computer that belongs to another school", async () => {
    const devices = [device({ id: "d9", school: "someone-else" })];

    await expect(
      runFix(
        fakePb([school({ licence_active: true })], devices),
        "ops",
        request({ fix: "restoreDevices", deviceIds: ["d9"] }),
      ),
    ).rejects.toThrow(/another school/);
    expect(devices[0].status).toBe("revoked");
  });

  it("needs at least one computer", async () => {
    await expect(
      runFix(fakePb([school()], []), "ops", request({ fix: "restoreDevices" })),
    ).rejects.toMatchObject({ status: 400 });
  });

  it("frees the seats of unused computers", async () => {
    const devices = [device({ id: "d1", status: "active" }), device({ id: "d2", status: "active" })];

    const result = await runFix(
      fakePb([school({ licence_active: true })], devices),
      "ops",
      request({ fix: "freeSeats", deviceIds: ["d1", "d2"] }),
    );

    expect(devices.map((d) => d.status)).toEqual(["revoked", "revoked"]);
    expect(result.message).toContain("Freed 2 seats");
    expect(audit[0]).toMatchObject({ action: "licence.device.remove" });
  });
});

describe("dismiss and reopen", () => {
  it("tells the licensing server for each recorded problem", async () => {
    await runFix(fakePb([], []), "ops@x.rw", request({ fix: "dismiss", schoolId: "", recordedIds: [4, 9] }));

    expect(calls.map((c) => c.path)).toEqual([
      "/api/v1/admin/support-issues/4/status",
      "/api/v1/admin/support-issues/9/status",
    ]);
    expect(calls[0].init?.body).toMatchObject({ status: "dismissed" });
    expect(calls[0].init?.actor).toBe("ops@x.rw");
  });

  it("reopens a dismissed problem", async () => {
    await runFix(fakePb([], []), "ops", request({ fix: "reopen", schoolId: "", recordedIds: [4] }));

    expect(calls[0].init?.body).toMatchObject({ status: "open" });
  });

  it("only works on reported problems", async () => {
    await expect(
      runFix(fakePb([], []), "ops", request({ fix: "dismiss", schoolId: "" })),
    ).rejects.toMatchObject({ status: 400 });
  });
});

describe("parseFixRequest", () => {
  it("rejects an unknown fix", () => {
    expect(() => parseFixRequest({ fix: "format-disk" })).toThrow(Forbidden);
    expect(() => parseFixRequest({})).toThrow(Forbidden);
  });

  it("keeps only well-formed ids", () => {
    const parsed = parseFixRequest({
      fix: "restoreDevices",
      schoolId: " s1 ",
      deviceIds: ["a", "", 5, " b "],
      recordedIds: [1, -2, 3.5, "7", 8],
    });

    expect(parsed).toEqual({
      fix: "restoreDevices",
      schoolId: "s1",
      deviceIds: ["a", "b"],
      recordedIds: [1, 8],
    });
  });
});
