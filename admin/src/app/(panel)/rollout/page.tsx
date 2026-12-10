import { RolloutConsole } from "@/components/rollout/rollout-console";
import { Notice, PageHeader } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";
import { rolloutOverview, type RolloutOverview } from "@/lib/fleet/server";

/**
 * IT rollout: hand a school's IT person one line to paste into any terminal.
 * It backs up and syncs the data already on each computer, installs the newest
 * build, and reports every step here as it happens.
 */
export default async function RolloutPage() {
  await currentAdminAccount();
  const enabled = licenceServerConfigured();
  let overview: RolloutOverview | null = null;
  let error = "";
  if (enabled) {
    try {
      overview = await rolloutOverview();
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The licensing server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="IT rollout"
        description="One command for a school's IT person to paste into cmd, PowerShell or a Linux terminal. On each computer it backs up the data, syncs what never reached the cloud, installs the newest build and reopens Kontaa, with every step shown here live."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL to the Python backend to use IT rollout.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {overview ? <RolloutConsole initial={overview} /> : null}
    </div>
  );
}
