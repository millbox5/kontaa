import { describe, expect, it } from "vitest";

import { EXPORT_ORDER, SYNC_COLLECTIONS } from "./pocketbase";

/**
 * `pb_hooks/sync.js` is the authority on what a school's data actually is. If a
 * collection is added there and this list is not updated, a school's export
 * silently loses it — which is exactly the kind of gap a backup is supposed to
 * close, so it is a test rather than a comment.
 */
const SYNC_ENTITIES = [
  "roles",
  "categories",
  "stores",
  "suppliers",
  "items",
  "users",
  "requisitions",
  "requisition_lines",
  "stock_takes",
  "stock_take_lines",
  "stock_movements",
];

describe("export order", () => {
  it("covers every collection the app syncs", () => {
    for (const entity of SYNC_ENTITIES) {
      expect(EXPORT_ORDER).toContain(entity);
    }
  });

  it("puts a parent before the rows that point at it", () => {
    expect(EXPORT_ORDER.indexOf("items")).toBeLessThan(EXPORT_ORDER.indexOf("requisition_lines"));
    expect(EXPORT_ORDER.indexOf("requisitions")).toBeLessThan(
      EXPORT_ORDER.indexOf("requisition_lines"),
    );
    expect(EXPORT_ORDER.indexOf("stock_takes")).toBeLessThan(
      EXPORT_ORDER.indexOf("stock_take_lines"),
    );
    expect(EXPORT_ORDER.indexOf("users")).toBeLessThan(EXPORT_ORDER.indexOf("school_users"));
  });

  it("matches the collections the panel is allowed to read", () => {
    expect([...EXPORT_ORDER].sort()).toEqual(
      [...SYNC_COLLECTIONS].filter((name) => name !== "schools").sort(),
    );
  });
});
