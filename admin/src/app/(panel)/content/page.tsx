import { ContentConsole } from "@/components/content/content-console";
import { Notice, PageHeader } from "@/components/ui";
import { contentOverview, type AppContentOverview } from "@/lib/content/server";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";

/**
 * What schools see on top of the app: the dashboard illustration and the
 * announcement banner. Installed apps check for changes every few minutes.
 */
export default async function ContentPage() {
  await currentAdminAccount();
  const enabled = licenceServerConfigured();
  let overview: AppContentOverview | null = null;
  let error = "";
  if (enabled) {
    try {
      overview = await contentOverview();
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="App content"
        description="The illustration on the app's dashboard and the announcement bar at the top of every screen. Write an announcement in as many languages as you like; each computer shows the one that matches its language. Apps pick up changes within a minute."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL to the Python backend to manage app content.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {overview ? <ContentConsole initial={overview} /> : null}
    </div>
  );
}
