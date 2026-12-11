import { FeedbackConsole } from "@/components/content/feedback-console";
import { Notice, PageHeader } from "@/components/ui";
import {
  contentOverview,
  type DirectFeedbackMessage,
  type Survey,
} from "@/lib/content/server";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";

/**
 * Feedback popups: ask everyone in the app (or one school) about a proposal,
 * then read the answers here.
 */
export default async function FeedbackPage({
  searchParams,
}: {
  searchParams: Promise<{ school?: string; person?: string }>;
}) {
  await currentAdminAccount();
  const { school = "", person = "" } = await searchParams;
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
        description="Ask a question in the app, target one person or a whole school, or read direct messages from Support. Popups reach open apps within about 8 seconds."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL to the Python backend to ask for feedback.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {list ? (
        <FeedbackConsole
          key={`${school}:${person}`}
          initial={list}
          initialMessages={messages}
          initialTarget={school ? { school, person } : undefined}
        />
      ) : null}
    </div>
  );
}
