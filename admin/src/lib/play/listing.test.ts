/**
 * The Play listing is validated here before a workflow is dispatched.
 *
 * A bad title or description would otherwise reach Google Play, fail the CI
 * run minutes later, and leave the operator with a GitHub log instead of the
 * field that is wrong.
 */

import { describe, expect, it } from "vitest";

import {
  DEFAULT_PLAY_LISTING,
  PLAY_LIMITS,
  parsePlayListing,
  playListingErrors,
  playWorkflowInputs,
} from "./listing";

describe("playListingErrors", () => {
  it("accepts the defaults", () => {
    expect(playListingErrors(DEFAULT_PLAY_LISTING)).toEqual([]);
  });

  it("rejects text over Play's limits", () => {
    const errors = playListingErrors({
      ...DEFAULT_PLAY_LISTING,
      title: "x".repeat(PLAY_LIMITS.title + 1),
      shortDescription: "x".repeat(PLAY_LIMITS.shortDescription + 1),
    });
    expect(errors).toHaveLength(2);
    expect(errors.join(" ")).toContain("Title");
    expect(errors.join(" ")).toContain("Short description");
  });

  it("rejects a blank field rather than sending an empty listing", () => {
    expect(playListingErrors({ ...DEFAULT_PLAY_LISTING, releaseNotes: "  " })).toContain(
      "Release notes is required.",
    );
  });
});

describe("parsePlayListing", () => {
  it("falls back to the checked-in metadata for blank fields", () => {
    const listing = parsePlayListing({ title: "", fullDescription: "" });
    expect(listing.title).toBe(DEFAULT_PLAY_LISTING.title);
    expect(listing.fullDescription).toBe(DEFAULT_PLAY_LISTING.fullDescription);
  });

  it("refuses an unknown track or status", () => {
    const listing = parsePlayListing({ track: "everywhere", releaseStatus: "later" });
    expect(listing.track).toBe(DEFAULT_PLAY_LISTING.track);
    expect(listing.releaseStatus).toBe(DEFAULT_PLAY_LISTING.releaseStatus);
  });
});

describe("playWorkflowInputs", () => {
  it("sends every input as a string, as GitHub requires", () => {
    const inputs = playWorkflowInputs(DEFAULT_PLAY_LISTING);
    expect(inputs.track).toBe("internal");
    expect(inputs.generate_screenshots).toBe("true");
    for (const value of Object.values(inputs)) expect(typeof value).toBe("string");
  });
});
