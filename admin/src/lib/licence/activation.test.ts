import type PocketBase from "pocketbase";
import { beforeEach, describe, expect, it } from "vitest";

import {
  ensureSchoolLicenceSchema,
  LICENCE_DEVICES_COLLECTION,
  LicenceInputError,
  parseSchoolLicenceUpdate,
  removeLicenceDevice,
  resetSchoolLicenceSchemaCache,
  seatsUsed,
  setSchoolLicence,
  type SchoolDeviceRow,
} from "./activation";

type Meta = {
  id: string;
  name: string;
  fields: { name: string; [key: string]: unknown }[];
  listRule: string | null;
  viewRule: string | null;
  createRule: string | null;
  updateRule: string | null;
  deleteRule: string | null;
};

type Call = { path: string; method: string; body?: Record<string, unknown> };

function meta(name: string, fields: string[] = []): Meta {
  return {
    id: `col_${name}`,
    name,
    fields: fields.map((field) => ({ name: field, type: "text" })),
    listRule: null,
    viewRule: null,
    createRule: null,
    updateRule: null,
    deleteRule: null,
  };
}

function stubPb(options: { schools: Meta; devices?: Meta; records?: Record<string, Record<string, unknown>> }) {
  const calls: Call[] = [];
  const records = options.records ?? {};
  let schools = options.schools;
  let devices = options.devices;

  const pb = {
    async send(path: string, init: { method?: string; body?: Record<string, unknown> } = {}) {
      const method = init.method ?? "GET";
      calls.push({ path, method, body: init.body });
      if (method === "GET") {
        const name = decodeURIComponent(path.split("/").pop() ?? "");
        if (name === "schools") return schools;
        if (name === LICENCE_DEVICES_COLLECTION && devices) return devices;
        throw Object.assign(new Error("Collection not found."), { status: 404 });
      }
      if (method === "POST") {
        const body = init.body ?? {};
        if (body.name === LICENCE_DEVICES_COLLECTION) {
          devices = {
            id: "col_devices",
            name: LICENCE_DEVICES_COLLECTION,
            fields: (body.fields as { name: string }[]) ?? [],
            listRule: null,
            viewRule: null,
            createRule: null,
            updateRule: null,
            deleteRule: null,
          };
        }
        return {};
      }
      if (method === "PATCH") {
        const fields = (init.body?.fields as { name: string }[]) ?? [];
        if (path.includes("schools")) schools = { ...schools, fields };
        else if (devices) devices = { ...devices, fields };
        return {};
      }
      return {};
    },
    collection(name: string) {
      return {
        async getList() {
          return { items: Object.values(records).filter((row) => row.__collection === name) };
        },
        async getOne(id: string) {
          const row = records[id];
          if (!row) throw Object.assign(new Error("Not found."), { status: 404 });
          return row;
        },
        async update(id: string, body: Record<string, unknown>) {
          records[id] = { ...(records[id] ?? { id }), ...body };
          return records[id];
        },
      };
    },
  } as unknown as PocketBase;

  return { pb, calls, records };
}

beforeEach(() => {
  resetSchoolLicenceSchemaCache();
});

describe("school licence checks", () => {
  it("accepts an active plan with a whole number of seats", () => {
    expect(
      parseSchoolLicenceUpdate(
        { schoolId: "rec_1", active: true, seats: 12, plan: "standard" },
        ["basic", "standard", "premium"],
      ),
    ).toEqual({ schoolId: "rec_1", active: true, seats: 12, plan: "standard" });
  });

  it("refuses zero seats on an active school", () => {
    expect(() =>
      parseSchoolLicenceUpdate(
        { schoolId: "rec_1", active: true, seats: 0, plan: "standard" },
        ["standard"],
      ),
    ).toThrow(LicenceInputError);
  });

  it("refuses a plan the operator did not configure", () => {
    expect(() =>
      parseSchoolLicenceUpdate(
        { schoolId: "rec_1", active: true, seats: 3, plan: "gold" },
        ["basic", "standard"],
      ),
    ).toThrow(/choose one of these plans/i);
  });

  it("refuses seats outside the range", () => {
    for (const seats of [-1, 1.5, 501]) {
      expect(() =>
        parseSchoolLicenceUpdate(
          { schoolId: "rec_1", active: true, seats, plan: "standard" },
          ["standard"],
        ),
      ).toThrow(/whole number/i);
    }
  });

  it("counts active computers, not phones or revoked devices", () => {
    const devices: SchoolDeviceRow[] = [
      { id: "1", status: "active", kind: "computer" },
      { id: "2", status: "active", kind: "phone" },
      { id: "3", status: "revoked", kind: "computer" },
      { id: "4", status: "active" },
    ];
    expect(seatsUsed(devices)).toBe(2);
  });
});

describe("PocketBase schema", () => {
  it("adds the three school fields without closing the schools rules", async () => {
    const schools = meta("schools", ["name", "code"]);
    schools.listRule = "school.id = @request.auth.school";
    const { pb, calls } = stubPb({ schools });

    await ensureSchoolLicenceSchema(pb);

    const patch = calls.find((call) => call.method === "PATCH" && call.path.includes("schools"));
    expect(patch).toBeTruthy();
    expect(patch?.body).not.toHaveProperty("listRule");
    expect((patch?.body?.fields as { name: string }[]).map((field) => field.name)).toEqual(
      expect.arrayContaining(["name", "code", "licence_active", "licence_seats", "licence_plan"]),
    );
  });

  it("creates the device collection superuser-only and related to schools", async () => {
    const { pb, calls } = stubPb({ schools: meta("schools", ["code"]) });

    await ensureSchoolLicenceSchema(pb);

    const create = calls.find((call) => call.method === "POST" && call.path === "/api/collections");
    expect(create?.body?.name).toBe(LICENCE_DEVICES_COLLECTION);
    expect(create?.body?.listRule).toBeNull();
    const relation = (create?.body?.fields as { name: string; collectionId?: string }[]).find(
      (field) => field.name === "school",
    );
    expect(relation?.collectionId).toBe("col_schools");
  });
});

describe("writes", () => {
  it("sets active, seats and plan on the school", async () => {
    const schools = meta("schools", [
      "code",
      "licence_active",
      "licence_seats",
      "licence_plan",
    ]);
    const devices = meta(LICENCE_DEVICES_COLLECTION, [
      "school",
      "install_id",
      "machine_id",
      "device_label",
      "app_version",
      "kind",
      "status",
      "last_seen_at",
    ]);
    const { pb, records } = stubPb({
      schools,
      devices,
      records: { rec_1: { id: "rec_1", code: "GH-1", licence_plan: "premium" } },
    });

    const updated = await setSchoolLicence(
      pb,
      { schoolId: "rec_1", active: true, seats: 4, plan: "premium" },
      ["premium"],
    );

    expect(updated).toMatchObject({ licence_active: true, licence_seats: 4, licence_plan: "premium" });
    expect(records.rec_1).toMatchObject({ licence_active: true, licence_seats: 4 });
  });

  it("does not let one school remove another school's device", async () => {
    const { pb } = stubPb({
      schools: meta("schools", ["code"]),
      devices: meta(LICENCE_DEVICES_COLLECTION, ["school", "status"]),
      records: { dev_1: { id: "dev_1", school: "rec_other", status: "active" } },
    });

    await expect(
      removeLicenceDevice(pb, { schoolId: "rec_1", deviceId: "dev_1" }),
    ).rejects.toThrow(/another school/i);
  });

  it("revokes a device that belongs to the school", async () => {
    const { pb, records } = stubPb({
      schools: meta("schools", ["code"]),
      devices: meta(LICENCE_DEVICES_COLLECTION, ["school", "status"]),
      records: { dev_1: { id: "dev_1", school: "rec_1", status: "active" } },
    });

    await removeLicenceDevice(pb, { schoolId: "rec_1", deviceId: "dev_1" });

    expect(records.dev_1.status).toBe("revoked");
  });
});
