/**
 * The guard that decides whether a panel page can render at all.
 *
 * Getting this wrong is what turns a stale token into a bare 500, so the three
 * answers the probe can give are asserted directly rather than trusted.
 */

import type PocketBase from "pocketbase";
import { describe, expect, it } from "vitest";

import { StaleAdminToken, assertAdminTokenLive } from "./pocketbase";

/** A client whose only network call is the probe's, wired to one outcome. */
function probeWith(outcome: { status?: number } | Error): PocketBase {
  return {
    send: async () => {
      if (outcome instanceof Error) throw outcome;
      throw Object.assign(new Error(`HTTP ${outcome.status}`), outcome);
    },
  } as unknown as PocketBase;
}

describe("assertAdminTokenLive", () => {
  it("calls the dead token a stale session, not a crash", async () => {
    await expect(assertAdminTokenLive(probeWith({ status: 401 }))).rejects.toBeInstanceOf(
      StaleAdminToken,
    );
  });

  it("treats a forbidden superuser the same way", async () => {
    await expect(assertAdminTokenLive(probeWith({ status: 403 }))).rejects.toBeInstanceOf(
      StaleAdminToken,
    );
  });

  it("counts a 404 as a live token", async () => {
    // PocketBase authenticates before it resolves a collection name, so a 404 here
    // means the token was accepted and only the name is unfamiliar.
    await expect(assertAdminTokenLive(probeWith({ status: 404 }))).resolves.toBeUndefined();
  });

  it("names the server when it simply cannot be reached", async () => {
    await expect(
      assertAdminTokenLive(probeWith(new TypeError("fetch failed"))),
    ).rejects.toThrow(/could not reach PocketBase at/u);
  });
});
