import {
  DeleteReleaseButton,
  DownloadReleaseForm,
  ImportReleaseForm,
  UploadReleaseForm,
} from "@/components/releases/release-forms";
import { Cell, Empty, Notice, Panel, Pill, Row, Table } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured, licenceServerUrl } from "@/lib/env";
import { formatMoment } from "@/lib/records";
import { listReleases, type ReleaseListing } from "@/lib/releases/server";

function megabytes(bytes: number): string {
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function downloadUrl(base: string | null, filename: string): string | null {
  return base ? `${base}/api/v1/app/download?file=${encodeURIComponent(filename)}` : null;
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
  await currentAdminAccount();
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
  let base: string | null = null;
  try {
    base = licenceServerUrl();
  } catch {
    base = null;
  }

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
          Set LICENCE_SERVER_URL to the Python backend to publish app releases.
        </Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}

      <Panel
        title="What schools are offered"
        description="What the app's update check returns for each platform: the highest published version."
      >
        {offered.length === 0 ? (
          <Empty>No build is published yet, so apps are not offered an update.</Empty>
        ) : (
          <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
            {offered.map((r) => {
              const href = downloadUrl(base, r.filename);
              return (
                <article
                  key={r.filename}
                  className="rounded-[14px] bg-surface-alt p-4 ring-1 ring-line"
                >
                  <div className="flex items-center justify-between gap-3">
                    <p className="text-[12px] uppercase tracking-[0.1em] text-ink-soft">
                      {r.platform}
                    </p>
                    <Pill tone="active">latest</Pill>
                  </div>
                  <p className="mt-1.5 font-[family-name:var(--font-display)] text-[22px] font-bold leading-none">
                    v{r.version}
                  </p>
                  <p className="mt-2 text-[12.5px] text-ink-soft">{megabytes(r.size)}</p>
                  <p className="mt-0.5 font-mono text-[11.5px] text-ink-faint">{r.filename}</p>
                  <p className="mt-1 text-[12px] text-ink-faint">
                    {formatMoment(r.publishedAt)}
                  </p>
                  {href ? (
                    <a
                      href={href}
                      className="mt-2.5 inline-block text-[12.5px] font-medium text-primary hover:underline"
                    >
                      Download build
                    </a>
                  ) : null}
                </article>
              );
            })}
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
        title="Download from a link"
        description="Paste a direct link to a build from GitHub, S3 or your CI. The licensing server downloads it with a progress bar and publishes it; the file never passes through this browser."
      >
        <DownloadReleaseForm suggestedVersion={nextVersion(listing)} />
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
          <Table head={["Platform", "Version", "File", "Size", "SHA-256", "Published", "", ""]}>
            {listing!.releases.map((r) => {
              const href = downloadUrl(base, r.filename);
              return (
                <Row key={r.filename}>
                  <Cell>{r.platform}</Cell>
                  <Cell>{r.version}</Cell>
                  <Cell className="font-mono text-[13px]">
                    {href ? (
                      <a href={href} className="text-primary hover:underline">
                        {r.filename}
                      </a>
                    ) : (
                      r.filename
                    )}
                  </Cell>
                  <Cell>{megabytes(r.size)}</Cell>
                  <Cell className="font-mono text-[11.5px] text-ink-faint">
                    <span title={r.sha256}>{r.sha256.slice(0, 10)}…</span>
                  </Cell>
                  <Cell className="text-[13px]">{formatMoment(r.publishedAt)}</Cell>
                  <Cell>{r.offered ? <Pill tone="active">offered</Pill> : null}</Cell>
                  <Cell>
                    <DeleteReleaseButton filename={r.filename} />
                  </Cell>
                </Row>
              );
            })}
          </Table>
        )}
      </Panel>
    </div>
  );
}
