import { Banknote, Eye, LifeBuoy, Users } from "lucide-react";

import { MagicBento } from "@/components/effects/magic-bento";
import { IssueBoard } from "@/components/issues/issue-board";
import { Notice, PageHeader, StatCard } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { loadIssues, type SourceName } from "@/lib/issues";
import { needsAttention } from "@/lib/issues-model";

export const metadata = { title: "Issues" };

const SOURCE_LABEL: Record<SourceName, string> = {
  schools: "Schools",
  devices: "Computers",
  payments: "Payments",
  releases: "App builds",
  reported: "Reported problems",
};

/** An older licensing server answers 404 for the issue endpoint; say what to do. */
function describe(source: SourceName, message: string): string {
  if (source === "reported" && /not found|404|405/i.test(message)) {
    return "The licensing server does not have the issue log yet. Deploy the updated backend and this fills in by itself.";
  }
  return message;
}

/**
 * What schools are stuck on, found from what the servers already see: refused
 * sign-ins the licensing server wrote down, payments that did not switch a
 * school on, and computers gone quiet. Most have a one-click fix.
 */
export default async function IssuesPage() {
  const { pb } = await currentAdmin();
  const snapshot = await loadIssues(pb, { fresh: true });
  const { issues, sources } = snapshot;

  const attention = issues.filter(needsAttention);
  const waiting = issues.filter((i) => i.kind === "inactive" || i.kind === "paid_not_active");
  const seats = issues.filter((i) => i.kind === "seat_limit" || i.kind === "device_revoked");
  const watching = issues.filter((i) => !needsAttention(i));

  const problems = (Object.keys(sources) as SourceName[]).filter(
    (name) => sources[name].state === "error",
  );
  const licensingOff = sources.reported.state === "off";

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Support"
        title="Issues"
        description="What schools' computers are stuck on, found from what the servers already see. Fix most of it with one click, no app update needed."
      />

      <MagicBento columns={4} rowHeight={176} gap={12} radius={14}>
        <StatCard
          label="Need a fix"
          value={attention.length}
          note={attention.length ? "Someone is blocked or money is waiting" : "Nobody is stuck right now"}
          tone={attention.length ? "danger" : "success"}
          icon={<LifeBuoy size={16} />}
        />
        <StatCard
          label="Waiting for activation"
          value={waiting.length}
          note={waiting.length ? "Schools whose computers are read-only" : "Every school that asked is on"}
          tone={waiting.length ? "warning" : "success"}
          icon={<Banknote size={16} />}
        />
        <StatCard
          label="Seat problems"
          value={seats.length}
          note={seats.length ? "No free seat, or a computer was removed" : "Every computer has its seat"}
          tone={seats.length ? "warning" : "success"}
          icon={<Users size={16} />}
        />
        <StatCard
          label="Worth watching"
          value={watching.length}
          note="Quiet or out-of-date computers"
          tone="info"
          icon={<Eye size={16} />}
        />
      </MagicBento>

      {licensingOff ? (
        <Notice>
          The licensing server is not configured (<code>LICENCE_SERVER_URL</code>), so refused sign-ins, payments
          and app builds are not available here. Only what PocketBase shows is checked.
        </Notice>
      ) : null}
      {problems.map((name) => (
        <Notice key={name} tone="error">
          {SOURCE_LABEL[name]} could not be checked: {describe(name, sources[name].message)}
        </Notice>
      ))}

      <IssueBoard issues={issues} generatedAt={snapshot.generatedAt} />

      <p className="max-w-3xl text-[12.5px] leading-relaxed text-ink-faint">
        Reported problems are written by the licensing server whenever a computer is refused at sign-in, so no app
        update is involved. They close themselves the next time that computer signs in successfully, and the page
        refreshes every 30 seconds.
      </p>
    </div>
  );
}
