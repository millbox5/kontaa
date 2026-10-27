/**
 * The order a full reset deletes in, and the phrase that unlocks it.
 *
 * A wrong order is not a cosmetic bug: PocketBase refuses to delete a row some
 * other collection still points at, so the wipe would stop halfway and leave a
 * tenant with no accounts but all its stock. The assertions below encode the
 * three relations that actually bind the schema together.
 */

import { describe, expect, it } from "vitest";

import { ADMIN_ACTIONS_COLLECTION, LICENCES_COLLECTION, SYNC_COLLECTIONS } from "./pocketbase";
import { TRUNCATE_COLLECTIONS } from "./system";
import { TRUNCATE_CONFIRMATION } from "./system-shared";

describe("TRUNCATE_COLLECTIONS", () => {
  it("covers every collection the app syncs, plus sessions and both panel collections", () => {
    for (const collection of SYNC_COLLECTIONS) {
      expect(TRUNCATE_COLLECTIONS).toContain(collection);
    }
    expect(TRUNCATE_COLLECTIONS).toContain("user_sessions");
    expect(TRUNCATE_COLLECTIONS).toContain(LICENCES_COLLECTION);
    expect(TRUNCATE_COLLECTIONS).toContain(ADMIN_ACTIONS_COLLECTION);
  });

  it("names each collection once", () => {
    expect(new Set(TRUNCATE_COLLECTIONS).size).toBe(TRUNCATE_COLLECTIONS.length);
  });

  it("deletes children before the rows they reference", () => {
    const before = (child: string, parent: string) => {
      expect(TRUNCATE_COLLECTIONS.indexOf(child)).toBeLessThan(
        TRUNCATE_COLLECTIONS.indexOf(parent),
      );
    };

    before("user_sessions", "users");
    before("user_sessions", "schools");
    before("department_approvers", "departments");
    before("department_approvers", "users");
    before("items", "departments");
    before("requisition_approvals", "requisitions");
    before("requisition_approvals", "users");
    before("requisition_lines", "requisitions");
    before("stock_take_lines", "stock_takes");
    before("school_users", "users");
    before("school_users", "schools");
    before("users", "schools");
    before("schools", LICENCES_COLLECTION);
  });

  it("clears the audit trail last, so the wipe's own entry is all that remains", () => {
    expect(TRUNCATE_COLLECTIONS.at(-1)).toBe(ADMIN_ACTIONS_COLLECTION);
  });
});

describe("TRUNCATE_CONFIRMATION", () => {
  it("is the exact phrase the dialog and the API both insist on", () => {
    expect(TRUNCATE_CONFIRMATION).toBe("DELETE ALL DATA");
  });
});
