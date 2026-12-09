import { FeedbackConsole } from "@/components/content/feedback-console";
import { Notice, PageHeader } from "@/components/ui";
import { surveys, type Survey } from "@/lib/content/server";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";

/**
 * Feedback popups: ask everyone in the app (or one school) about a proposal,
 * then read the answers here.
 */
export default async function FeedbackPage() {
  await currentAdmin();
  const enabled = licenceServerConfigured();
  let list: Survey[] | null = null;
  let error = "";
  if (enabled) {
    try {
      list = await surveys();
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The Kontaa server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="Feedback"
        description="Put a question on screen in the app: rate something, pick an option, say yes or no to a proposal, or write an answer. Write it in any languages; each computer shows its own. The popup appears within about a minute, and the answers arrive here with who sent them."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to ask for feedback.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {list ? <FeedbackConsole initial={list} /> : null}
    </div>
  );
}
