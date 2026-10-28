/**
 * Plan codes shared by the server and the browser.
 *
 * The signing module imports Node's crypto, so the panel's forms cannot import
 * the constants from there without pulling crypto into the client bundle.
 */

export const LICENCE_PLANS = ["basic", "standard", "premium"] as const;
export type LicencePlan = (typeof LICENCE_PLANS)[number];
