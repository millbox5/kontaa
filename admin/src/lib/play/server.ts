/**
 * Google Play publishing, through the licensing server.
 *
 * The panel holds no Play credentials and no GitHub token. It sends the
 * listing to the licensing server, which already has a GitHub repository and
 * token, and that server dispatches .github/workflows/play.yml. The signed
 * AAB, upload keystore and Play OAuth refresh credentials stay in GitHub Actions.
 */

import { call } from "@/lib/licence/server";
import { playWorkflowInputs, type PlayListing } from "./listing";

export interface PlayRun {
  id: number;
  runNumber: number;
  status: string;
  conclusion: string | null;
  event: string;
  branch: string;
  title: string;
  createdAt: string;
  updatedAt: string;
  url: string;
}

export interface PlayStatus {
  configured: boolean;
  repo: string;
  workflow: string;
  ref: string;
}

interface PlayRuns extends PlayStatus {
  runs: PlayRun[];
}

/** Whether the licensing server can dispatch the workflow, and from where. */
export async function playStatus(): Promise<PlayStatus> {
  return call<PlayStatus>("/api/v1/admin/play");
}

/** Asks the licensing server to start the Play workflow with this listing. */
export async function dispatchPlayPublish(
  listing: PlayListing,
  actor: string,
): Promise<{ workflow: string; ref: string; url: string }> {
  return call("/api/v1/admin/play/publish", {
    body: playWorkflowInputs(listing),
    actor,
  });
}

/** Starts Google OAuth and returns the URL for the browser consent page. */
export async function startPlayOAuth(actor: string): Promise<{ url: string }> {
  return call("/api/v1/admin/play/oauth/start", {
    method: "POST",
    body: {},
    actor,
  });
}

/** The last few Play runs, newest first. */
export async function listPlayRuns(limit = 10): Promise<PlayRun[]> {
  const payload = await call<PlayRuns>(`/api/v1/admin/play/runs?limit=${limit}`);
  return payload.runs;
}

/**
 * Play credentials live as GitHub Actions secrets, nothing else.
 *
 * The licensing server encrypts a submitted value with the repository's public
 * key and PUTs it to GitHub's secrets API. Actions secrets are write-only:
 * afterwards GitHub can only report that the name exists and when it was last
 * replaced — so that is all this panel ever shows, and the operator is warned
 * to keep their own copy of the files.
 */
export type PlayCredentialField =
  | "service_account_json"
  | "oauth_credentials_json"
  | "keystore_base64"
  | "keystore_password"
  | "key_alias"
  | "key_password";

export interface PlayCredentialState {
  field: PlayCredentialField;
  secret: string;
  label: string;
  present: boolean;
  updatedAt: string | null;
}

export interface PlayCredentialStatus {
  configured: boolean;
  repo: string;
  credentials: PlayCredentialState[];
}

/** Which secrets are set on the repository, and since when. Never their values. */
export async function playCredentialStatus(): Promise<PlayCredentialStatus> {
  return call<PlayCredentialStatus>("/api/v1/admin/play/credentials");
}

/** Encrypts what was sent and writes it as Actions secrets; empty fields untouched. */
export async function savePlayCredentials(
  values: Partial<Record<PlayCredentialField, string>>,
  actor: string,
): Promise<PlayCredentialStatus> {
  return call<PlayCredentialStatus>("/api/v1/admin/play/credentials", {
    method: "PUT",
    body: values,
    actor,
  });
}
