/**
 * Values shared by the danger-zone page (a client component) and the route that
 * performs the wipe (server only).
 *
 * Kept in its own module so the browser bundle never imports `system.ts`, which
 * reaches for the licensing server and the superuser token.
 */

/** The exact phrase the operator types, and the API insists on. */
export const TRUNCATE_CONFIRMATION = "DELETE ALL DATA";

/** How many rows a collection holds, for the "what will go" summary. */
export interface CollectionTotal {
  collection: string;
  count: number;
}

/** How many rows a wipe actually removed from one collection. */
export interface CollectionTally {
  collection: string;
  deleted: number;
}

export interface TruncateOutcome {
  collections: CollectionTally[];
  /** Rows removed from the licensing server, or null when it is not configured. */
  server: Record<string, number> | null;
}
