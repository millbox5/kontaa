/**
 * A small in-memory throttle for the sign-in form.
 *
 * PocketBase already limits auth attempts per record; this stops a burst of
 * wrong passwords from reaching it at all, and keeps a bad actor off the panel
 * while their source address is still obvious.
 *
 * State lives in this process, so it assumes the single container the panel
 * ships as (`Dockerfile`). Two instances would each keep their own counters — a
 * reason to move this to PocketBase or Redis if the panel is ever scaled out.
 */

const MAX_ATTEMPTS = 5;
const WINDOW_MS = 15 * 60 * 1000;
const LOCKOUT_MS = 15 * 60 * 1000;

interface Bucket {
  attempts: number;
  firstAttemptAt: number;
  lockedUntil: number;
}

const buckets = new Map<string, Bucket>();

export interface LockState {
  locked: boolean;
  /** Seconds the caller still has to wait; 0 when not locked. */
  retryAfter: number;
  attemptsLeft: number;
}

export function inspect(key: string): LockState {
  const bucket = buckets.get(key);
  if (!bucket) return { locked: false, retryAfter: 0, attemptsLeft: MAX_ATTEMPTS };

  if (bucket.lockedUntil > Date.now()) {
    return {
      locked: true,
      retryAfter: Math.ceil((bucket.lockedUntil - Date.now()) / 1000),
      attemptsLeft: 0,
    };
  }
  return {
    locked: false,
    retryAfter: 0,
    attemptsLeft: Math.max(0, MAX_ATTEMPTS - bucket.attempts),
  };
}

/** Records a failed attempt and locks the key once the window fills up. */
export function recordFailure(key: string): LockState {
  const now = Date.now();
  let bucket = buckets.get(key);

  if (!bucket || now - bucket.firstAttemptAt > WINDOW_MS) {
    bucket = { attempts: 0, firstAttemptAt: now, lockedUntil: 0 };
    buckets.set(key, bucket);
  }
  bucket.attempts += 1;
  if (bucket.attempts >= MAX_ATTEMPTS) {
    bucket.lockedUntil = now + LOCKOUT_MS;
  }
  prune(now);
  return inspect(key);
}

/** A good password clears the window, so one typo cannot lock a colleague out. */
export function recordSuccess(key: string): void {
  buckets.delete(key);
}

/** Keeps the map from growing without bound on a long-lived process. */
function prune(now: number): void {
  for (const [key, bucket] of buckets) {
    const expired =
      bucket.lockedUntil > now ? false : now - bucket.firstAttemptAt > WINDOW_MS;
    if (expired) buckets.delete(key);
  }
}

/** Best available client identity behind a proxy, for the lockout key. */
export function clientKey(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for");
  const first = forwarded?.split(",")[0]?.trim();
  return first || request.headers.get("x-real-ip") || "local";
}
