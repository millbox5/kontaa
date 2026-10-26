import {
  DeleteReleaseButton,
  ImportReleaseForm,
  UploadReleaseForm,
} from "@/components/releases/release-forms";
import { Cell, Empty, Notice, Panel, Pill, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import { formatMoment } from "@/lib/records";
import { listReleases, type ReleaseListing } from "@/lib/releases/server";

function megabytes(bytes: number): string {
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function nextVersion(listing: ReleaseListing | null): string {
  const versions = (listing?.releases ?? []).map((r) => r.version.split(".").map(Number));
  if (versions.length === 0) return "";
  versions.sort((a, b) => b[0] - a[0] || b[1] - a[1] || b[2] - a[2]);
  const [major, minor, patch] = versions[0];
  return `${major}.${minor}.${patch + 1}`;
}

/**
 * Publishing app updates. Installed apps check the licence server at start-up
 * and every few hours, and update themselves to the highest version published
 * for their platform: Windows and Linux restart on the new version, Android
 * opens its installer.
 */
export default async function ReleasesPage() {
  await currentAdmin();
  const enabled = licenceServerConfigured();
  let listing: ReleaseListing | null = null;
  let error = "";
  if (enabled) {
    try {
      listing = await listReleases();
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing server could not be read.";
    }
  }
  const offered = (listing?.releases ?? []).filter((r) => r.offered);

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">App releases</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Publish a build here and every installed app on that platform updates itself: Windows
          and Linux download it in the background and restart on the new version; Android opens
          its installer.
        </p>
      </header>

      {!enabled ? (
        <Notice tone="error">
          Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to publish app releases.
        </Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}

      <Panel title="What schools are offered" description="The highest version per platform.">
        {offered.length === 0 ? (
          <Empty>No build is published yet, so apps are not offered an update.</Empty>
        ) : (
          <div className="flex flex-wrap gap-6">
            {offered.map((r) => (
              <div key={r.filename}>
                <p className="text-[13px] uppercase tracking-wide text-ink-soft">{r.platform}</p>
                <p className="text-[22px] font-medium">{r.version}</p>
                <p className="text-[13px] text-ink-faint">{formatMoment(r.publishedAt)}</p>
              </div>
            ))}
          </div>
        )}
      </Panel>

      <Panel
        title="Import from a GitHub release"
        description="Each tagged release built by CI carries update-ready builds for Windows, Linux and Android. The server downloads them directly; nothing large goes through your browser."
      >
        <ImportReleaseForm enabled={Boolean(listing?.githubImport)} />
      </Panel>

      <Panel
        title="Upload a build"
        description="For a build you have on this computer. The file is renamed for auto-update automatically."
      >
        <UploadReleaseForm suggestedVersion={nextVersion(listing)} />
      </Panel>

      <Panel title="Published builds" description="Removing a build takes it out of the update offer.">
        {(listing?.releases ?? []).length === 0 ? (
          <Empty>Nothing published yet.</Empty>
        ) : (
          <Table head={["Platform", "Version", "File", "Size", "Published", "", ""]}>
            {listing!.releases.map((r) => (
              <Row key={r.filename}>
                <Cell>{r.platform}</Cell>
                <Cell>{r.version}</Cell>
                <Cell className="font-mono text-[13px]">{r.filename}</Cell>
                <Cell>{megabytes(r.size)}</Cell>
                <Cell className="text-[13px]">{formatMoment(r.publishedAt)}</Cell>
                <Cell>{r.offered ? <Pill tone="active">offered</Pill> : null}</Cell>
                <Cell>
                  <DeleteReleaseButton filename={r.filename} />
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
