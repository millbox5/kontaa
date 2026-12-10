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
    expect(script).toContain("BACKED UP");
    expect(script).toContain("kontaa-business-backup");
    expect(script).toContain("$hasExistingInstall = $deviceApks.Count -gt 0");
    expect(script).toContain("adb -s $serial uninstall $package");
    expect(script).toContain("adb -s $serial install $apk");
    expect(script).not.toContain("adb -s $serial install -r $apk");
    expect(script).toContain("Turn off USB debugging");
    expect(script).not.toContain("Invoke-Expression");

    const dataBackup = script.indexOf("pull $deviceBackupPath $schoolBackup");
    const apkBackup = script.indexOf("pull $deviceApks[$i] $localApk");
    const uninstall = script.indexOf("uninstall $package");
    const install = script.indexOf("install $apk");
    expect(dataBackup).toBeGreaterThanOrEqual(0);
    expect(dataBackup).toBeLessThan(apkBackup);
    expect(apkBackup).toBeLessThan(uninstall);
    expect(uninstall).toBeLessThan(install);
  });

  it("generates an interactive, checksum-verified Linux installer", () => {
    const script = buildAndroidRolloutBashScript("https://api.kontaa.kaascan.com");

    expect(script).toContain("set -Eeuo pipefail");
    expect(script).toContain("umask 077");
    expect(script).toContain('data_root="${XDG_DATA_HOME:-$HOME/.local/share}/kontaa/android-rollout"');
    expect(script).toContain("platform-tools-latest-linux.zip");
    expect(script).toContain("sha256sum --check");
    expect(script).toContain("Type INSTALL to continue");
    expect(script).toContain("BACKED UP");
    expect(script).toContain("kontaa-business-backup");
    expect(script).toMatch(/if \(\(\$\{#installed_apks\[@\]\} > 0\)\); then/);
    expect(script).toContain('uninstall "$package"');
    expect(script).toContain('install "$apk"');
    expect(script).not.toContain('install -r "$apk"');
    expect(script).toContain("Turn off USB debugging");

    const dataBackup = script.indexOf('pull "$device_backup" "$school_backup"');
    const apkBackup = script.indexOf('pull "$remote_apk" "$local_apk"');
    const uninstall = script.indexOf('uninstall "$package"');
    const install = script.indexOf('install "$apk"');
    expect(dataBackup).toBeGreaterThanOrEqual(0);
    expect(dataBackup).toBeLessThan(apkBackup);
    expect(apkBackup).toBeLessThan(uninstall);
    expect(uninstall).toBeLessThan(install);
    expect(() => execFileSync("bash", ["-n"], { input: script })).not.toThrow();
  });
});
