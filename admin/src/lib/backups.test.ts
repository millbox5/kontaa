import { describe, expect, it } from "vitest";

import { assertSafeKey, formatSize, normaliseName } from "./backups";

/**
 * A backup name becomes a path on the server's disk, so these are the checks
 * that keep an operator's typo from turning into something else.
 */
describe("backup names", () => {
  it("adds the extension PocketBase requires", () => {
    expect(normaliseName("pre-upgrade")).toBe("pre-upgrade.zip");
    expect(normaliseName("already.zip")).toBe("already.zip");
  });

  it("flattens anything that could escape a single path component", () => {
    expect(normaliseName("../../etc/passwd")).toBe("etc-passwd.zip");
    expect(normaliseName("two words/here")).toBe("two-words-here.zip");
    expect(normaliseName("   ")).toMatch(/^kontaa-\d{14}\.zip$/);
  });

  it("refuses a key that is not one plain file name", () => {
    expect(() => assertSafeKey("school.zip")).not.toThrow();
    expect(() => assertSafeKey("../school.zip")).toThrow();
    expect(() => assertSafeKey("school")).toThrow();
    expect(() => assertSafeKey("")).toThrow();
  });
});

describe("sizes", () => {
  it("reads like a person would say it", () => {
    expect(formatSize(0)).toBe("0 B");
    expect(formatSize(2048)).toBe("2.0 KB");
    expect(formatSize(40 * 1024 * 1024)).toBe("40 MB");
  });
});
