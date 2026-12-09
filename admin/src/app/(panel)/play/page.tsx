import Image from "next/image";

import { PlayCredentialsForm } from "@/components/play/credentials-form";
import { PlayPublishForm } from "@/components/play/play-form";
import { Cell, Empty, Notice, Panel, Pill, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import {
  listPlayRuns,
  playCredentialStatus,
  playStatus,
  type PlayCredentialStatus,
  type PlayRun,
  type PlayStatus,
} from "@/lib/play/server";
import { DEFAULT_PLAY_LISTING } from "@/lib/play/listing";
import { formatMoment } from "@/lib/records";

function runLabel(run: PlayRun): string {
  return run.status === "completed" ? (run.conclusion ?? "completed") : run.status;
}

function runTone(run: PlayRun): "active" | "pending" | "revoked" | "neutral" {
  if (run.conclusion === "success") return "active";
  if (run.conclusion === "failure" || run.conclusion === "timed_out") return "revoked";
  if (run.status !== "completed") return "pending";
  return "neutral";
}

/**
 * Google Play publishing. The panel edits the listing and asks the licensing
 * server to run the same workflow a version tag runs, so the AAB and publishing
 * credentials stay in CI and the panel needs no GitHub token.
 */
export default async function PlayPage({
  searchParams,
}: {
  searchParams: Promise<{ google?: string }>;
}) {
  await currentAdmin();
  const { google } = await searchParams;
  const serverConfigured = licenceServerConfigured();
  let status: PlayStatus | null = null;
  let runs: PlayRun[] = [];
  let error = "";
  if (serverConfigured) {
    try {
      status = await playStatus();
      if (status.configured) runs = await listPlayRuns(10);
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing server could not be read.";
    }
  }
  // Credential state is fetched apart from the runs: a token that can dispatch
  // but may lack Secrets: read should not blank the whole page.
  let credentialStatus: PlayCredentialStatus | null = null;
  let credentialError = "";
  if (serverConfigured && status?.configured) {
    try {
      credentialStatus = await playCredentialStatus();
    } catch (cause) {
      credentialError =
        cause instanceof Error ? cause.message : "The credential state could not be read.";
    }
  }
  const enabled = Boolean(status?.configured);
  const workflow = status?.workflow ?? "play.yml";
  const ref = status?.ref ?? "main";

  return (
    <div className="space-y-6">
<<<<<<< HEAD
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Play Store</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Publish the Android app to Google Play with this listing, its release notes and
          screenshots generated from the app. The panel asks the licensing server to start
          the same CI workflow a version tag runs; the signed AAB and Play publishing
          credentials stay in GitHub Actions.
        </p>
=======
      <header className="flex flex-col justify-between gap-4 sm:flex-row sm:items-center">
        <div>
          <h1 className="text-[28px] font-bold leading-tight text-ink">Play Store</h1>
          <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
            Publish the Android app to Google Play with this listing, its release notes and
            screenshots generated from the app. The panel asks the licensing server to start
            the same CI workflow a version tag runs; the signed AAB and the Play key stay in
            GitHub Actions.
          </p>
        </div>
        <a
          href="https://play.google.com/store/apps/details?id=com.kontaa.app"
          target="_blank"
          rel="noreferrer"
          aria-label="View Kontaa on Google Play"
          className="inline-flex shrink-0 rounded-[10px] outline-offset-4 focus-visible:outline focus-visible:outline-2 focus-visible:outline-primary"
        >
          <Image
            src="/brand/google-play-badge-en.png"
            alt="Get it on Google Play"
            width={646}
            height={250}
            className="h-auto w-[170px]"
            priority
          />
        </a>
>>>>>>> 2d2d1c8f67f1469a6c89570470f08b1bb18d0c32
      </header>

      {!serverConfigured ? (
        <Notice tone="error">
          Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to publish to Google Play from this
          panel.
        </Notice>
      ) : status && !status.configured ? (
        <Notice tone="error">
          Set GITHUB_RELEASES_REPO and a GITHUB_TOKEN with Actions: write on the licensing
          server. The workflow is <span className="font-mono">{workflow}</span>.
        </Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {google === "connected" ? (
        <Notice tone="ok">
          Google Play is connected. The workflow can now publish using this account.
        </Notice>
      ) : google === "denied" ? (
        <Notice tone="error">Google authorization was cancelled. No account was connected.</Notice>
      ) : google === "failed" ? (
        <Notice tone="error">Google Play could not be connected. Check OAuth setup and try again.</Notice>
      ) : null}

      <Panel
        title="Store listing"
        description="Blank fields keep the checked-in fastlane metadata. Play rejects text over its character limits, so the panel checks them first."
      >
        <PlayPublishForm defaults={DEFAULT_PLAY_LISTING} enabled={enabled} />
      </Panel>

      <Panel
        title="Play credentials"
        description="Connect a Google account with Play Console release access in one step. The Android upload keystore and its passwords are still saved as write-only GitHub Actions secrets."
      >
        {credentialError ? (
          <Notice tone="error">
            {credentialError} Status requires GITHUB_TOKEN “Secrets: read”; saving credentials
            requires “Secrets: write” on {status?.repo}.
          </Notice>
        ) : null}
        {credentialStatus ? (
          <PlayCredentialsForm
            initial={credentialStatus.credentials}
            repo={credentialStatus.repo}
            enabled={enabled}
          />
        ) : (
          <Empty>
            {enabled
              ? "The credential state is unavailable; publishing still works."
              : "Configure the licensing server's GitHub access before saving credentials."}
          </Empty>
        )}
      </Panel>

      <Panel
        title="Recent publishes"
        description={
          enabled
            ? `Workflow ${workflow} on ${ref}. A draft stays in Play Console until someone reviews and rolls it out.`
            : "Configure the licensing server's GitHub access to see recent runs."
        }
      >
        {!enabled ? (
          <Empty>Nothing to show yet.</Empty>
        ) : runs.length === 0 ? (
          <Empty>No Play publish has run yet.</Empty>
        ) : (
          <Table head={["Run", "Status", "Track / branch", "Started", ""]}>
            {runs.map((run) => (
              <Row key={run.id}>
                <Cell>
                  <span className="font-medium">#{run.runNumber}</span>
                  <span className="ml-2 text-[12.5px] text-ink-faint">{run.event}</span>
                </Cell>
                <Cell>
                  <Pill tone={runTone(run)}>{runLabel(run)}</Pill>
                </Cell>
                <Cell className="text-[13px]">{run.branch || "—"}</Cell>
                <Cell className="text-[13px]">{formatMoment(run.createdAt)}</Cell>
                <Cell>
                  <a
                    href={run.url}
                    target="_blank"
                    rel="noreferrer"
                    className="text-[13px] font-medium text-primary hover:underline"
                  >
                    Open run
                  </a>
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>

      <Panel
        title="What the workflow does"
        description="Everything is in .github/workflows/play.yml."
      >
        <ol className="list-decimal space-y-1.5 pl-5 text-[13.5px] text-ink-soft">
          <li>Builds the signed AAB from the current default branch.</li>
          <li>
            Renders the app&apos;s own screens at 1080×1920 with the demo school and copies
            up to eight of them into the Play listing.
          </li>
          <li>Writes the title, short description, full description and release notes.</li>
          <li>Uploads the AAB and listing through the Google Play Developer API.</li>
        </ol>
      </Panel>
    </div>
  );
}
