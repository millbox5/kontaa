import { execFileSync } from "node:child_process";
import { describe, expect, it } from "vitest";

import {
  buildAndroidRolloutBashScript,
  buildAndroidRolloutScript,
  rolloutApiOrigin,
} from "./android-rollout";

describe("Android rollout guide", () => {
  it("uses only a trusted HTTPS API origin", () => {
    expect(rolloutApiOrigin("https://api.kontaa.kaascan.com/")).toBe(
      "https://api.kontaa.kaascan.com",
    );
    expect(() => rolloutApiOrigin("http://api.example.test")).toThrow(/HTTPS/);
    expect(rolloutApiOrigin("https://example.test/path")).toBe("https://example.test");
  });

  it("generates a guarded, checksum-verified PowerShell installer", () => {
    const script = buildAndroidRolloutScript("https://api.kontaa.kaascan.com");

    expect(script).toContain("Run as administrator");
    expect(script).toContain('$api/api/v1/app/update?platform=android&currentVersion=0.0.0');
    expect(script).toContain("Get-FileHash");
    expect(script).toContain("Type INSTALL to continue");
    expect(script).toContain("install -r");
    expect(script).toContain("Turn off USB debugging");
    expect(script).not.toContain("Invoke-Expression");
    expect(script).not.toMatch(/adb -s \$serial uninstall/);
  });

  it("generates an interactive, checksum-verified Linux installer", () => {
    const script = buildAndroidRolloutBashScript("https://api.kontaa.kaascan.com");

    expect(script).toContain("set -Eeuo pipefail");
    expect(script).toContain("platform-tools-latest-linux.zip");
    expect(script).toContain("sha256sum --check");
    expect(script).toContain("Type INSTALL to continue");
    expect(script).toContain('install -r "$apk"');
    expect(script).toContain("Turn off USB debugging");
    expect(script).not.toMatch(/adb -s .* uninstall/);
    expect(() => execFileSync("bash", ["-n"], { input: script })).not.toThrow();
  });
});
