import { FeedbackConsole } from "@/components/content/feedback-console";
import { Notice, PageHeader } from "@/components/ui";
import {
  contentOverview,
  type DirectFeedbackMessage,
  type Survey,
} from "@/lib/content/server";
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
  let messages: DirectFeedbackMessage[] = [];
  let error = "";
  if (enabled) {
    try {
      const overview = await contentOverview();
      list = overview.surveys ?? [];
      messages = overview.feedbackMessages ?? [];
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The Kontaa server could not be read.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Infrastructure"
        title="Feedback"
        description="Ask a question in the app, target someone active, or read direct messages sent from Support. Popups reach open apps within about 8 seconds."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL and LICENCE_ADMIN_TOKEN to ask for feedback.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {list ? <FeedbackConsole initial={list} initialMessages={messages} /> : null}
    </div>
  );
}
