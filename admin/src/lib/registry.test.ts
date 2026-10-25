/**
 * What the panel writes into its own collections, and what it does when the
 * server's shape disagrees.
 *
 * Both halves earned these tests the hard way. A minted key used to be sent with
 * camelCase keys into a collection whose fields are snake_case, so `licence_id` —
 * the unique one — arrived empty, and every create failed with PocketBase's fixed
 * "Failed to create record.". An existing name used to be trusted without looking
 * at it, which is how the panel aimed at a collection that was not its own.
 */

import type PocketBase from "pocketbase";
import { beforeEach, describe, expect, it } from "vitest";

import { ADMIN_ACTIONS_COLLECTION, LICENCES_COLLECTION } from "./pocketbase";
import {
  ensureCollections,
  recordLicence,
  resetCollectionsCache,
  type LicenceRow,
} from "./registry";

/** The columns the panel writes. Spelled out, not imported: this is the contract. */
const LICENCE_COLUMNS = [
  "licence_id",
  "school_id",
  "school_name",
  "plan",
  "seats",
  "issued_at",
  "expires_at",
  "duration_label",
  "machine_id",
  "issued_to",
  "notes",
  "key",
  "status",
  "revoked_reason",
  "created_by",
];

const ACTION_COLUMNS = ["actor", "action", "target", "school", "note"];

const ROW: LicenceRow = {
  licenceId: "lic_0f2c1a9b",
  schoolId: "NEWTON",
  schoolName: "Ecole Nouvelle",
  plan: "standard",
  seats: 12,
  issuedAt: "2026-10-25T14:03:22Z",
  expiresAt: "2027-10-25T14:03:22Z",
  durationLabel: "1y",
  machineId: "",
  issuedTo: "M. Habimana",
  notes: "renewal",
  key: "eyJ2IjoxfQ.abc",
  status: "active",
  revokedReason: "",
};

type Call = { path: string; method: string; body?: Record<string, unknown> };

/**
 * A PocketBase that only remembers.
 *
 * `read` answers a collection lookup, `write` answers a create or a patch, and
 * `created` collects the bodies handed to `collection().create()` — which is the
 * thing that was wrong in the first place.
 */
function stubPb(options: {
  read: (name: string) => unknown | Error;
  write?: (body: Record<string, unknown> | undefined) => unknown | Error;
}): { pb: PocketBase; calls: Call[]; created: Record<string, unknown>[] } {
  const calls: Call[] = [];
  const created: Record<string, unknown>[] = [];

  const pb = {
    async send(path: string, init: { method?: string; body?: Record<string, unknown> } = {}) {
      const method = init.method ?? "GET";
      calls.push({ path, method, body: init.body });
      if (method === "GET") {
        const name = decodeURIComponent(path.split("/").pop() ?? "");
        const answer = options.read(name);
        if (answer instanceof Error) throw answer;
        return answer;
      }
      const answer = options.write?.(init.body) ?? {};
      if (answer instanceof Error) throw answer;
      return answer;
    },
    collection(name: string) {
      return {
        async create(body: Record<string, unknown>) {
          calls.push({ path: `/api/collections/${name}/records`, method: "POST", body });
          created.push(body);
          return { id: "rec_1" };
        },
      };
    },
  } as unknown as PocketBase;

  return { pb, calls, created };
}

/** A collection record that already has everything, superuser-only. */
function complete(name: string, columns: string[]): Record<string, unknown> {
  return {
    id: `col_${name}`,
    name,
    fields: columns.map((field, index) => ({ id: `f${index}`, name: field, type: "text" })),
    listRule: null,
    viewRule: null,
    createRule: null,
    updateRule: null,
    deleteRule: null,
  };
}

/** Every panel collection, already in the shape the panel wants. */
function matching(name: string): Record<string, unknown> {
  return complete(
    name,
    name === LICENCES_COLLECTION ? LICENCE_COLUMNS : ACTION_COLUMNS,
  );
}

function httpError(status: number, message: string, data?: Record<string, unknown>): Error {
  return Object.assign(new Error(message), { status, message, data });
}

beforeEach(() => {
  resetCollectionsCache();
});

describe("recordLicence", () => {
  it("writes the field names the schema has, and no others", async () => {
    const { pb, created } = stubPb({ read: matching });

    const record = await recordLicence(pb, "admin@kontaa.test", ROW);

    expect(record).toEqual({ id: "rec_1" });
    expect(Object.keys(created[0]).sort()).toEqual([...LICENCE_COLUMNS].sort());
    expect(created[0].licence_id).toBe(ROW.licenceId);
    expect(created[0].created_by).toBe("admin@kontaa.test");
    expect(created[0]).not.toHaveProperty("licenceId");
  });

  it("keeps an optional date empty rather than null", async () => {
    const { pb, created } = stubPb({ read: matching });

    await recordLicence(pb, "admin@kontaa.test", { ...ROW, expiresAt: null, machineId: null });

    expect(created[0].expires_at).toBe("");
    expect(created[0].machine_id).toBe("");
  });
});

describe("ensureCollections", () => {
  it("creates a collection the server does not have", async () => {
    const { pb, calls } = stubPb({ read: () => httpError(404, "Collection not found.") });

    await ensureCollections(pb);

    const posts = calls.filter((call) => call.method === "POST");
    expect(posts.map((call) => call.body?.name).sort()).toEqual(
      [ADMIN_ACTIONS_COLLECTION, LICENCES_COLLECTION].sort(),
    );

    const licences = posts.find((call) => call.body?.name === LICENCES_COLLECTION);
    expect((licences?.body?.fields as { name: string }[]).map((field) => field.name)).toEqual(
      LICENCE_COLUMNS,
    );
    expect(licences?.body?.listRule).toBeNull();
  });

  it("does nothing when the collections already match", async () => {
    const { pb, calls } = stubPb({ read: matching });

    await ensureCollections(pb);

    expect(calls.filter((call) => call.method !== "GET")).toEqual([]);
  });

  it("adds a missing field without dropping the ones the server has", async () => {
    const { pb, calls } = stubPb({
      read: (name) => {
        if (name === ADMIN_ACTIONS_COLLECTION) return complete(name, ACTION_COLUMNS);
        // An older registry: two fields, and strangers can list it.
        return {
          id: "col_licences",
          name,
          fields: [
            { id: "keep_1", name: "school_id", type: "text", max: 0 },
            { id: "keep_2", name: "plan", type: "text", system: false },
          ],
          listRule: "",
          viewRule: null,
          createRule: null,
          updateRule: null,
          deleteRule: null,
        };
      },
    });

    await ensureCollections(pb);

    const patch = calls.find((call) => call.method === "PATCH");
    const fields = patch?.body?.fields as { id?: string; name: string }[];
    // Echoed first, so a replaced list cannot lose what was already there.
    expect(fields.slice(0, 2)).toEqual([
      { id: "keep_1", name: "school_id", type: "text", max: 0 },
      { id: "keep_2", name: "plan", type: "text", system: false },
    ]);
    expect(new Set(fields.map((field) => field.name))).toEqual(new Set(LICENCE_COLUMNS));
    expect(fields).toHaveLength(LICENCE_COLUMNS.length);
    expect(patch?.body?.listRule).toBeNull();
    expect(patch?.path).toBe("/api/collections/col_licences");
  });

  it("names the server's own reason when a create is refused", async () => {
    const { pb } = stubPb({
      read: () => httpError(404, "Collection not found."),
      write: () =>
        httpError(400, "Failed to create a collection.", {
          code: "validation_collection_name_not_unique",
          name: "Collection with that name already exists.",
        }),
    });

    await expect(ensureCollections(pb)).rejects.toThrow(
      /name: Collection with that name already exists/u,
    );
  });
});
