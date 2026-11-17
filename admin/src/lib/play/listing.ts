/**
 * The Google Play listing the panel can publish.
 *
 * These defaults match `fastlane/metadata/android/en-US/`, so a tag build that
 * never touches the panel still uploads a complete listing. The panel only
 * overrides the fields an operator edits, and the CI workflow writes those
 * values into the same files before fastlane reads them.
 *
 * Kept free of Node imports: the client form uses the limits and the
 * validation too.
 */

export const PLAY_TRACKS = ["internal", "alpha", "beta", "production"] as const;
export type PlayTrack = (typeof PLAY_TRACKS)[number];

export const PLAY_RELEASE_STATUSES = ["draft", "completed"] as const;
export type PlayReleaseStatus = (typeof PLAY_RELEASE_STATUSES)[number];

export interface PlayListing {
  title: string;
  shortDescription: string;
  fullDescription: string;
  releaseNotes: string;
  track: PlayTrack;
  releaseStatus: PlayReleaseStatus;
  generateScreenshots: boolean;
}

export const PLAY_LIMITS = {
  title: 30,
  shortDescription: 80,
  fullDescription: 4000,
  releaseNotes: 500,
} as const;

export const DEFAULT_PLAY_LISTING: PlayListing = {
  title: "Kontaa School Stock",
  shortDescription:
    "Offline-first stock and requisition management for Rwandan schools.",
  fullDescription: `Kontaa is the stock management system built for Rwandan schools. It keeps the store, departments and school leadership on the same page, even when the internet is not.

Track every item
• Record stock in, stock out and transfers between the store and departments.
• Set reorder levels and see what is running low before a lesson is affected.
• Organise items by category, supplier and department.

Requisitions that move
• Staff raise requests from their phone or computer.
• Department heads and the head teacher approve with a clear audit trail.
• Generate printable requisition forms and need lists with the school's logo.

Reports and accountability
• Stock balances, movement history and department spending at a glance.
• Export reports for meetings, audits and district reporting.
• Every change is recorded, so the school can answer "who took what, and when?".

Works offline
• The app keeps working when the connection drops and syncs when it returns.
• Designed for the real conditions of a Rwandan school, not a perfect network.

Built for schools
• Separate roles for storekeepers, department heads, teachers and administrators.
• English interface with Rwandan school terminology.
• Licence activation and support from the Kontaa team.

Kontaa helps a school spend less time chasing paper and more time running the school.`,
  releaseNotes: "Bug fixes and performance improvements.",
  track: "internal",
  releaseStatus: "draft",
  generateScreenshots: true,
};

function text(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

/** Reads a submitted listing, falling back to the defaults for blank fields. */
export function parsePlayListing(input: Record<string, unknown>): PlayListing {
  const track = text(input.track) as PlayTrack;
  const releaseStatus = text(input.releaseStatus) as PlayReleaseStatus;
  return {
    title: text(input.title) || DEFAULT_PLAY_LISTING.title,
    shortDescription:
      text(input.shortDescription) || DEFAULT_PLAY_LISTING.shortDescription,
    fullDescription:
      text(input.fullDescription) || DEFAULT_PLAY_LISTING.fullDescription,
    releaseNotes: text(input.releaseNotes) || DEFAULT_PLAY_LISTING.releaseNotes,
    track: PLAY_TRACKS.includes(track) ? track : DEFAULT_PLAY_LISTING.track,
    releaseStatus: PLAY_RELEASE_STATUSES.includes(releaseStatus)
      ? releaseStatus
      : DEFAULT_PLAY_LISTING.releaseStatus,
    generateScreenshots: input.generateScreenshots !== false,
  };
}

/** Play's own limits, checked before a dispatch so the run does not fail late. */
export function playListingErrors(listing: PlayListing): string[] {
  const errors: string[] = [];
  const checks: [keyof typeof PLAY_LIMITS, string, string][] = [
    ["title", listing.title, "Title"],
    ["shortDescription", listing.shortDescription, "Short description"],
    ["fullDescription", listing.fullDescription, "Full description"],
    ["releaseNotes", listing.releaseNotes, "Release notes"],
  ];
  for (const [key, value, label] of checks) {
    const limit = PLAY_LIMITS[key];
    if (!value.trim()) errors.push(`${label} is required.`);
    else if (value.trim().length > limit) {
      errors.push(`${label} is ${value.trim().length} characters; Play allows ${limit}.`);
    }
  }
  return errors;
}

/** The `workflow_dispatch` inputs the Play workflow expects. */
export function playWorkflowInputs(listing: PlayListing): Record<string, string> {
  return {
    track: listing.track,
    release_status: listing.releaseStatus,
    title: listing.title,
    short_description: listing.shortDescription,
    full_description: listing.fullDescription,
    release_notes: listing.releaseNotes,
    generate_screenshots: String(listing.generateScreenshots),
  };
}
