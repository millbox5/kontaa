/**
 * Reading fields off records whose exact schema lives on a server I cannot
 * inspect from here.
 *
 * The panel is written against the collections `pb_hooks/sync.js` maintains,
 * and that file is honest about drift: it reads `full_name` but falls back to
 * `name`, `username` or `email`. The same tolerance belongs here, because a
 * missing field should show as an empty column, not as a crashed page. PocketBase
 * also writes dates as `YYYY-MM-DD HH:MM:SS` in UTC and returns `""` for an
 * absent date, which is not what an operator wants to read.
 */

export type RecordLike = Record<string, unknown>;

/** First non-empty string among `keys`. */
export function text(record: RecordLike | null | undefined, ...keys: string[]): string {
  if (!record) return "";
  for (const key of keys) {
    const value = record[key];
    if (typeof value === "string" && value.trim()) return value.trim();
    if (typeof value === "number") return String(value);
  }
  return "";
}

export function number(
  record: RecordLike | null | undefined,
  ...keys: string[]
): number | null {
  if (!record) return null;
  for (const key of keys) {
    const value = record[key];
    if (typeof value === "number" && Number.isFinite(value)) return value;
    if (typeof value === "string" && value.trim()) {
      const parsed = Number(value);
      if (Number.isFinite(parsed)) return parsed;
    }
  }
  return null;
}

/**
 * PocketBase 0.22 and the app's SQLite rows disagree about booleans: the server
 * gives `true`, the sync hook writes `1`. Both mean the same thing here.
 */
export function flag(record: RecordLike | null | undefined, ...keys: string[]): boolean {
  if (!record) return false;
  for (const key of keys) {
    const value = record[key];
    if (typeof value === "boolean") return value;
    if (value === 1 || value === "1") return true;
  }
  return false;
}

/** A date as an operator reads it: `25 Oct 2026, 14:30`. Blank when absent. */
export function moment(record: RecordLike | null | undefined, ...keys: string[]): string {
  return formatMoment(text(record, ...keys));
}

/** The same, for a timestamp already in hand rather than inside a record. */
export function formatMoment(raw: string): string {
  if (!raw) return "";
  const at = parsePocketDate(raw);
  if (!at) return raw;
  return new Intl.DateTimeFormat("en-GB", {
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    timeZone: "UTC",
  }).format(at);
}

/** Just the day part, for licence terms where the hour is noise. */
export function day(record: RecordLike | null | undefined, ...keys: string[]): string {
  const raw = text(record, ...keys);
  const at = raw ? parsePocketDate(raw) : null;
  if (!at) return "";
  return new Intl.DateTimeFormat("en-GB", {
    day: "2-digit",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  }).format(at);
}

/**
 * PocketBase returns `YYYY-MM-DD HH:MM:SS` with no zone marker, and that string
 * is UTC; `new Date(...)` would otherwise read it as local time.
 */
export function parsePocketDate(value: string): Date | null {
  const trimmed = value.trim();
  if (!trimmed) return null;
  const iso = /^[\d-]{10}[ T][\d:]{8}(\.\d+)?Z?$/.test(trimmed)
    ? `${trimmed.replace(" ", "T").replace(/Z$/, "")}Z`
    : trimmed;
  const at = new Date(iso);
  return Number.isNaN(at.getTime()) ? null : at;
}

/** True when the instant has passed, treating a missing date as "never". */
export function isPast(value: string | null | undefined): boolean {
  const at = value ? parsePocketDate(value) : null;
  return at !== null && at.getTime() <= Date.now();
}

/**
 * `YYYY-MM-DD HH:MM:SS`, which is what a PocketBase date field stores. Licence
 * keys use `…Z` ISO strings, so one of the two has to be converted, and the
 * server's spelling wins because these rows are written to the server.
 */
export function toPocketDate(instant: string | null): string {
  if (!instant) return "";
  const at = parsePocketDate(instant);
  return at ? at.toISOString().slice(0, 19).replace("T", " ") : "";
}

/** The instant a PocketBase date field holds, in the licence key's format. */
export function toIsoInstant(value: string): string | null {
  const at = value ? parsePocketDate(value) : null;
  return at ? at.toISOString().replace(/\.\d{3}Z$/, "Z") : null;
}

/**
 * Whether a timestamp is inside the last day.
 *
 * This lives here rather than in a page because reading the clock is not
 * something a render should do — Next's lint rule says so, and it is right: a
 * component that re-renders would change its own answer.
 */
export function withinLastDay(value: string): boolean {
  const at = parsePocketDate(value);
  if (!at) return false;
  return at.getTime() > Date.now() - 24 * 60 * 60 * 1000;
}
