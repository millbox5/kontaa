/**
 * Names shared by the browser and the server.
 *
 * These live here because `src/lib/session.ts` needs `node:crypto`, and a
 * client component importing that would drag Node into the bundle. Names have
 * no dependencies, so this file can go anywhere.
 */

/** httpOnly cookie holding the sealed superuser token. */
export const SESSION_COOKIE = "kontaa_admin";
/** Readable mirror of the CSRF value, for the double-submit header. */
export const CSRF_COOKIE = "kontaa_csrf";
/** Header a mutating request must carry. */
export const CSRF_HEADER = "x-kontaa-csrf";
