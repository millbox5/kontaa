/**
 * The deletion safety net, pinned by test.
 *
 * The behaviour that matters here is what the panel must never do: hard-delete
 * a row something still points at, or claim a purge is safe when a pointer
 * could not be read. These tests fake PocketBase's collection metadata and
 * record responses so the scan, the tombstone payloads and the refusal of a
 * referenced purge are all asserted without a server.
 */

import { describe, expect, it } from "vitest";

import type PocketBase from "pocketbase";

import {
  dependencyFilter,
  dependencyMessage,
  findDependencies,
  loadCollectionMetas,
  purge,
  recordLabel,
  restore,
  softRemove,
} from "./deletions";
import { Forbidden } from "./auth";
import type { RelationPointer } from "./deletions";

function pointer(over: Partial<RelationPointer> = {}): RelationPointer {
  return {
    collection: "requisitions",
    field: "requested_by",
    target: "users",
    required: true,
    cascadeDelete: false,
    maxSelect: 1,
    ...over,
  };
}

/** The users/schools/requisitions shape the panel runs against. */
const COLLECTION_ITEMS = [
  {
    id: "pb_users",
    name: "users",
    fields: [
      { type: "text", name: "username", required: true },
      { type: "text", name: "deleted_at" },
      { type: "text", name: "status" },
    ],
  },
  {
    id: "pb_schools",
    name: "schools",
    fields: [{ type: "text", name: "code" }, { type: "text", name: "deleted_at" }],
  },
  {
    id: "pb_requisitions",
    name: "requisitions",
    fields: [
      { type: "text", name: "code" },
      { type: "text", name: "deleted_at" },
      { type: "relation", name: "requested_by", collectionId: "pb_users", required: true, maxSelect: 1 },
      { type: "relation", name: "school", collectionId: "pb_schools", required: true, maxSelect: 1 },
    ],
  },
  {
    id: "pb_sessions",
    name: "user_sessions",
    fields: [
      { type: "text", name: "install_id" },
      { type: "relation", name: "user", collectionId: "pb_users", required: true, cascadeDelete: true, maxSelect: 1 },
    ],
  },
];

function fakePb(handlers: {
  getList?: (collection: string, filter: string) => { totalItems: number; items: { id: string }[] } | Error;
  updates?: Record<string, Record<string, unknown>>;
  deleted?: string[];
}): PocketBase {
  return {
    send: async () => ({ items: COLLECTION_ITEMS }),
    collection: (name: string) => ({
      getList: async (_page: number, _size: number, query: { filter?: string }) => {
        if (handlers.getList) {
          const answer = handlers.getList(name, query.filter ?? "");
          if (answer instanceof Error) throw answer;
          return answer;
        }
        return { totalItems: 0, items: [] };
      },
      update: async (_id: string, payload: Record<string, unknown>) => {
        if (handlers.updates) handlers.updates[name] = payload;
        return { id: _id, ...payload };
      },
      delete: async (id: string) => {
        handlers.deleted?.push(id);
        return true;
      },
    }),
  } as unknown as PocketBase;
}

describe("loadCollectionMetas", () => {
  it("resolves relation targets through the collectionId→name map", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const users = metas.find((meta) => meta.name === "users")!;
    const pointing = metas
      .flatMap((meta) => meta.pointers)
      .filter((p) => p.target === "users")
      .map((p) => `${p.collection}.${p.field}`)
      .sort();
    expect(pointing).toEqual(["requisitions.requested_by", "user_sessions.user"]);
    expect(users.hasDeletedAt).toBe(true);
    expect(users.fields).toContain("username");
  });

  it("flags the tombstone exactly where it exists", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const byName = new Map(metas.map((meta) => [meta.name, meta]));
    expect(byName.get("requisitions")!.hasDeletedAt).toBe(true);
    expect(byName.get("user_sessions")!.hasDeletedAt).toBe(false);
  });
});

describe("dependencyFilter", () => {
  it("matches a single relation exactly, and a multi relation by contains", () => {
    expect(dependencyFilter(pointer(), "abc", false)).toBe(`requested_by = 'abc'`);
    expect(dependencyFilter(pointer({ maxSelect: 0 }), "abc", false)).toBe(`requested_by ~ 'abc'`);
  });

  it("ignores rows the holder already tombstoned", () => {
    expect(dependencyFilter(pointer(), "abc", true)).toBe(`requested_by = 'abc' && deleted_at = ''`);
  });

  it("escapes quotes so an id cannot bend the filter", () => {
    expect(dependencyFilter(pointer(), "a'b\\c", false)).toBe(`requested_by = 'a\\'b\\\\c'`);
  });
});

describe("findDependencies", () => {
  it("reports every collection with live rows pointing at the record", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const deps = await findDependencies(
      fakePb({
        getList: (collection) =>
          collection === "requisitions"
            ? { totalItems: 3, items: [{ id: "r1" }, { id: "r2" }, { id: "r3" }] }
            : { totalItems: 0, items: [] },
      }),
      metas,
      "users",
      "u1",
    );
    expect(deps).toHaveLength(1);
    expect(deps[0]).toMatchObject({ collection: "requisitions", field: "requested_by", count: 3 });
  });

  it("treats an unreadable pointer as a blocker, not a pass", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const deps = await findDependencies(
      fakePb({ getList: () => new Error("boom") }),
      metas,
      "users",
      "u1",
    );
    expect(deps.every((dep) => dep.count === -1)).toBe(true);
    expect(deps.length).toBeGreaterThan(0);
  });

  it("refuses a purge while a required reference is live", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const deleted: string[] = [];
    const pb = fakePb({
      getList: (collection) =>
        collection === "requisitions"
          ? { totalItems: 1, items: [{ id: "r1" }] }
          : { totalItems: 0, items: [] },
      deleted,
    });
    await expect(purge(pb, metas, "users", "u1", "bursar")).rejects.toBeInstanceOf(Forbidden);
    expect(deleted).toEqual([]);
  });

  it("deletes only after a clean scan", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const deleted: string[] = [];
    await purge(fakePb({ deleted }), metas, "user_sessions", "s1", "install-9");
    expect(deleted).toEqual(["s1"]);
  });
});

describe("tombstone payloads", () => {
  it("stamps deleted_at, and for users also the flags the sync hooks honour", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const updates: Record<string, Record<string, unknown>> = {};
    await softRemove(fakePb({ updates }), metas, "users", "u1");
    expect(updates.users!.status).toBe("suspended");
    expect(updates.users!.is_active).toBe(false);
    expect(String(updates.users!.deleted_at)).toMatch(/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/);
  });

  it("clears the tombstone and re-enables on restore", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    const updates: Record<string, Record<string, unknown>> = {};
    await restore(fakePb({ updates }), metas, "users", "u1");
    expect(updates.users!.deleted_at).toBe("");
    expect(updates.users!.status).toBe("active");
  });

  it("refuses to tombstone a collection that has no deleted_at field", async () => {
    const metas = await loadCollectionMetas(fakePb({}));
    await expect(softRemove(fakePb({}), metas, "user_sessions", "s1")).rejects.toBeInstanceOf(Forbidden);
  });
});

describe("dependencyMessage", () => {
  it("names collection, field and sample ids so an operator knows what to delete first", () => {
    const message = dependencyMessage("bursar", [
      { collection: "requisitions", field: "requested_by", count: 2, sample: ["r1", "r2"] },
      { collection: "department_approvers", field: "user", count: 5, sample: ["a1", "a2", "a3"] },
    ]);
    expect(message).toContain("requisitions.requested_by [r1, r2]");
    expect(message).toContain("5 rows in department_approvers.user [a1, a2, a3, …]");
    expect(message).toContain("Remove");
  });
});

describe("recordLabel", () => {
  it("prefers the identifier an operator reads over the raw id", () => {
    expect(recordLabel({ id: "u1", code: "GH-9558" })).toBe("GH-9558");
    expect(recordLabel({ id: "u1", username: "bursar" })).toBe("bursar");
    expect(recordLabel({ id: "u1" })).toBe("u1");
  });
});
