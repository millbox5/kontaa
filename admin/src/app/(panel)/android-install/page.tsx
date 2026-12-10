import { AndroidRolloutConsole } from "@/components/rollout/android-rollout-console";
import { Notice, PageHeader, Panel } from "@/components/ui";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";
import type { AndroidRolloutState } from "@/lib/android-rollout";

export default async function AndroidInstallPage() {
  let state: AndroidRolloutState | null = null;
  let error = "";
  if (licenceServerConfigured()) {
    try {
      state = await call<AndroidRolloutState>(
        "/api/v1/admin/settings/android-rollout",
      );
    } catch (cause) {
      error =
        cause instanceof Error
          ? cause.message
          : "Could not read the Android rollout settings.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="Updating guide"
        description="Publish a shareable guide that helps school staff update Kontaa on Android, Windows and Linux. Disable or rotate its public link at any time."
      />
      {!licenceServerConfigured() ? (
        <Notice tone="error">
          Set <code>LICENCE_SERVER_URL</code> to the Python backend to manage public rollout links.
        </Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {state ? (
        <AndroidRolloutConsole initial={state} />
      ) : (
        <Panel
          title="Public updating guide"
          description="The page has its own unguessable share URL and contains no admin credentials."
        >
          <p className="text-[13px] text-ink-soft">
            Enable the page to create a shareable link for school staff.
          </p>
        </Panel>
      )}
    </div>
  );
}
