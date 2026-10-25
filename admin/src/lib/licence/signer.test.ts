/**
 * Pins the panel's licence signer to the reference implementation.
 *
 * The fixture in `signer.fixture.json` was produced by
 * `tools/rssms-license/rssms_license.py` — the tool that issues every key today.
 * If this file goes red, a school would paste a key into the app and be told it
 * is not valid, so the assertions are about bytes, not behaviour.
 *
 * The vendor's private key is gitignored, so signing is exercised against an
 * ephemeral key generated here. Byte parity with Python is still proven: Node
 * verifies the Python signature over the bytes Node computes, which can only
 * succeed if both agree on what was signed.
 */

import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

import fixture from "./signer.fixture.json";
import {
  LICENCE_PLANS,
  LicenceSigningError,
  canonicalBytes,
  decodeKey,
  durationLabel,
  encodeBase64Url,
  encodeKey,
  formatInstant,
  issueLicence,
  verifyLicence,
  type LicencePayload,
} from "./signer";

const golden = fixture.payload as unknown as LicencePayload;

/** An Ed25519 pair in the PEM form `issueLicence` expects. */
function ephemeralVendor() {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  return {
    privatePem: privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
    publicPem: publicKey.export({ type: "spki", format: "pem" }).toString(),
  };
}

describe("canonical bytes match the Python CLI", () => {
  it("reproduces the exact signed bytes", () => {
    const bytes = canonicalBytes(golden);
    expect(bytes.toString("base64")).toBe(fixture.canonical_b64);
  });

  it("leaves non-ASCII raw instead of escaping it", () => {
    const text = canonicalBytes(golden).toString("utf8");
    expect(text).toContain("École Primaire Mukiza");
    expect(text).not.toContain("\\u");
  });

  it("excludes the signature it carries", () => {
    expect(canonicalBytes(golden).toString("utf8")).not.toContain("signature");
  });

  it("refuses a field the format does not define", () => {
    const rogue = { ...golden, extra: "surprise" } as unknown as LicencePayload;
    expect(() => canonicalBytes(rogue)).toThrow(LicenceSigningError);
  });
});

describe("a key issued by the CLI verifies here", () => {
  it("accepts the Python signature against the app's public key", () => {
    const result = verifyLicence(fixture.key, fixture.public_key_pem);
    expect(result.ok).toBe(true);
    expect(result.payload?.school_id).toBe("GH-9558");
  });

  it("is checking the same public key the app ships", () => {
    // The sentence above is only true if the fixture's half and the bundled half
    // are still one key. A rotation that forgets the fixture would otherwise make
    // this suite green while every school's activation fails.
    const bundled = readFileSync(
      new URL("../../../../assets/keys/public.pem", import.meta.url),
      "utf8",
    );
    expect(fixture.public_key_pem.trim()).toBe(bundled.trim());
  });

  it("encodes the same payload to the same token, byte for byte", () => {
    expect(encodeKey(golden)).toBe(fixture.key);
  });

  it("reports an altered key as not issued here", () => {
    const tampered = { ...golden, seats: 500 };
    const result = verifyLicence(encodeKey(tampered), fixture.public_key_pem);
    expect(result.ok).toBe(false);
    expect(result.note).toContain("signature does not check out");
  });

  it("sees a key signed by somebody else's private key as invalid", () => {
    const { privatePem } = ephemeralVendor();
    const foreign = issueLicence(
      { schoolCode: "GH-9558", plan: "standard", seats: 5, duration: "1y" },
      privatePem,
    );
    const result = verifyLicence(foreign.key, fixture.public_key_pem);
    expect(result.ok).toBe(false);
  });

  it("will not read the older shared-secret format", () => {
    expect(decodeKey("eyJhIjoxfQ.abcdefghijklmnop")).toBeNull();
    expect(verifyLicence("eyJhIjoxfQ.abcdefghijklmnop", fixture.public_key_pem).ok).toBe(
      false,
    );
  });
});

describe("issuing a key", () => {
  const issuedAt = new Date("2026-01-01T00:00:00Z");

  it("round-trips through the verifier", () => {
    const vendor = ephemeralVendor();
    const { key, payload } = issueLicence(
      {
        schoolCode: "RS-1234",
        schoolName: "Group Scolaire Espoir",
        plan: "standard",
        seats: 12,
        duration: "1y",
        issuedTo: "Head teacher",
        notes: "first term",
        issuedAt,
      },
      vendor.privatePem,
    );

    expect(verifyLicence(key, vendor.publicPem).ok).toBe(true);
    expect(payload.issued_at).toBe("2026-01-01T00:00:00Z");
    expect(payload.expires_at).toBe("2027-01-01T00:00:00Z");
    expect(payload.duration_label).toBe("1 year");
    expect(payload.machine_id).toBeNull();
    expect(LICENCE_PLANS).toContain(payload.plan);
  });

  it("is deterministic for the same inputs", () => {
    const vendor = ephemeralVendor();
    const request = {
      schoolCode: "RS-1234",
      plan: "premium" as const,
      seats: 3,
      duration: "90d",
      licenceId: "fixed-id",
      issuedAt,
    };
    expect(issueLicence(request, vendor.privatePem).key).toBe(
      issueLicence(request, vendor.privatePem).key,
    );
  });

  it("labels the term the operator chose, as the CLI does", () => {
    const vendor = ephemeralVendor();
    const labels: Record<string, string> = {};
    for (const duration of ["90d", "180d", "1y", "2y", "lifetime"]) {
      labels[duration] = issueLicence(
        { schoolCode: "RS-1", plan: "basic", seats: 1, duration, issuedAt },
        vendor.privatePem,
      ).payload.duration_label;
    }
    expect(labels).toEqual({
      "90d": "90 days",
      "180d": "180 days",
      "1y": "1 year",
      "2y": "2 years",
      lifetime: "lifetime",
    });
  });

  it("gives a lifetime key no end date", () => {
    const vendor = ephemeralVendor();
    const { payload } = issueLicence(
      { schoolCode: "RS-1", plan: "basic", seats: 1, duration: "lifetime", issuedAt },
      vendor.privatePem,
    );
    expect(payload.expires_at).toBeNull();
    expect(verifyLicence(encodeKey(payload), vendor.publicPem).ok).toBe(true);
  });

  it("falls back to the school code for a missing name", () => {
    const vendor = ephemeralVendor();
    const { payload } = issueLicence(
      { schoolCode: "RS-77", plan: "standard", seats: 4, duration: "1y", issuedAt },
      vendor.privatePem,
    );
    expect(payload.school_name).toBe("RS-77");
  });

  it("refuses inputs a school could not activate", () => {
    const vendor = ephemeralVendor();
    const base = { plan: "basic" as const, seats: 1, duration: "1y" };
    expect(() =>
      issueLicence({ ...base, schoolCode: "  " }, vendor.privatePem),
    ).toThrow(LicenceSigningError);
    expect(() =>
      issueLicence({ ...base, schoolCode: "RS-1", seats: 0 }, vendor.privatePem),
    ).toThrow(LicenceSigningError);
    expect(() =>
      issueLicence({ ...base, schoolCode: "RS-1", duration: "5s" }, vendor.privatePem),
    ).toThrow(LicenceSigningError);
    expect(() =>
      issueLicence(
        { ...base, schoolCode: "RS-1", plan: "unlimited" as never },
        vendor.privatePem,
      ),
    ).toThrow(LicenceSigningError);
  });
});

describe("small format helpers", () => {
  it("writes timestamps without milliseconds", () => {
    expect(formatInstant(new Date("2026-03-05T07:08:09.123Z"))).toBe(
      "2026-03-05T07:08:09Z",
    );
  });

  it("drops base64 padding", () => {
    expect(encodeBase64Url(Buffer.from("a"))).toBe("YQ");
  });

  it("derives a label from a bare length when no unit was asked for", () => {
    expect(durationLabel(90 * 86_400)).toBe("12 weeks");
    expect(durationLabel(null)).toBe("lifetime");
  });

  it("reads a good key's payload without checking it", () => {
    expect(decodeKey(fixture.key)?.plan).toBe("premium");
  });
});
