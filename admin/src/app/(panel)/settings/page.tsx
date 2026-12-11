import { BackgroundPicker } from "@/components/settings/background-picker";
import { SmtpForm, type SmtpState } from "@/components/settings/smtp-form";
import { ThemePanel } from "@/components/settings/theme-panel";
import { Notice, PageHeader, Panel } from "@/components/ui";
import { licenceServerConfigured } from "@/lib/env";
import { call } from "@/lib/licence/server";

/**
 * Server settings an operator can change without a redeploy. Today this is the
 * SMTP account used to email sign-in and password codes; when it is empty the
 * backend writes the code to its log instead, which is fine for a demo but not
 * for a real school.
 */
export default async function SettingsPage() {
  if (!licenceServerConfigured()) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader title="Settings" eyebrow="System" description="Email and server credentials." />
        <ThemePanel />
        <Panel title="Background" description="Choose the animated background displayed behind the panel.">
          <BackgroundPicker />
        </Panel>
        <Notice tone="error">
          The backend URL is not configured for this panel (set <code>LICENCE_SERVER_URL</code>). Point it at the
          Kontaa backend to edit SMTP here.
        </Notice>
      </div>
    );
  }

  let smtp: SmtpState | null = null;
  let error = "";
  try {
    smtp = await call<SmtpState>("/api/v1/admin/settings/smtp");
  } catch (cause) {
    error = cause instanceof Error ? cause.message : "Could not read the SMTP settings.";
  }

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        title="Settings"
        eyebrow="System"
        description="Email and server credentials, applied without a redeploy."
      />
      <ThemePanel />
      <Panel title="Background" description="Choose the animated background displayed behind the panel.">
        <BackgroundPicker />
      </Panel>
      <Panel
        title="Email (SMTP)"
        description="The account the backend uses to send sign-in and password codes. Leave empty to keep codes in the server log."
      >
        {smtp ? <SmtpForm initial={smtp} /> : <Notice tone="error">{error}</Notice>}
      </Panel>
    </div>
  );
}
