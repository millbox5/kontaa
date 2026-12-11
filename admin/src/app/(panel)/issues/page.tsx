import { Cell, Empty, Notice, PageHeader, Panel, Pill, Row, Select, Table } from "@/components/ui";
import { SupportIssueActions } from "@/components/issues/support-issue-actions";
import { formatMoment } from "@/lib/records";
import {
  listSupportIssues,
  type SupportIssueListing,
  type SupportIssueStatus,
} from "@/lib/support-issues";

export const metadata = { title: "Issues" };

const VALID_STATUSES = new Set<SupportIssueStatus>(["open", "resolved", "dismissed"]);

function reasonLabel(reason: string): string {
  const labels: Record<string, string> = {
    inactive: "School is inactive",
    device_revoked: "Computer was removed",
    seat_limit: "No free seat",
    no_school: "Account has no school",
    school_missing: "School record missing",
  };
  return labels[reason] ?? reason.replace(/_/g, " ");
}

export default async function IssuesPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const { status: requestedStatus } = await searchParams;
  const status = VALID_STATUSES.has(requestedStatus as SupportIssueStatus)
    ? (requestedStatus as SupportIssueStatus)
    : "open";

  let issues: SupportIssueListing = {
    issues: [],
    counts: { open: 0, resolved: 0, dismissed: 0 },
  };
  let error = "";
  try {
    issues = await listSupportIssues(status);
  } catch (cause) {
    error = cause instanceof Error ? cause.message : "Support issues could not be loaded.";
    issues = { issues: [], counts: { open: 0, resolved: 0, dismissed: 0 } };
  }

  const count = issues.counts[status];
  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Support"
        title="Issues"
        description="Review computer sign-in problems recorded by the Python backend, and resolve or dismiss them."
      />
      {error ? <Notice tone="error">{error}</Notice> : null}
      <Panel title={`${count} ${status} issue${count === 1 ? "" : "s"}`}>
        <form action="/issues" className="mb-4 max-w-xs">
          <label className="block">
            <span className="mb-1 block text-[12px] font-medium text-ink-soft">Status</span>
            <Select name="status" defaultValue={status}>
              {(["open", "resolved", "dismissed"] as const).map((value) => (
                <option key={value} value={value}>
                  {value} ({issues.counts[value]})
                </option>
              ))}
            </Select>
          </label>
        </form>
        {issues.issues.length === 0 ? (
          <Empty>{error ? "The issue list is unavailable." : `No ${status} issues.`}</Empty>
        ) : (
          <Table head={["Problem", "School", "Computer", "Attempts", "Last seen", "Status", ""]}>
            {issues.issues.map((issue) => (
              <Row key={issue.id}>
                <Cell>
                  <span className="block text-[14px] font-medium">{reasonLabel(issue.reason)}</span>
                  <span className="block text-[12px] text-ink-faint">{issue.message}</span>
                </Cell>
                <Cell className="font-mono text-[13px]">{issue.schoolCode || "—"}</Cell>
                <Cell>
                  <span className="block text-[13px]">{issue.deviceLabel || "Unnamed computer"}</span>
                  <span className="block font-mono text-[11px] text-ink-faint">
                    {issue.installId || issue.machineId}
                  </span>
                </Cell>
                <Cell className="text-[13px]">{issue.occurrences}</Cell>
                <Cell className="text-[13px]">{issue.lastSeen ? formatMoment(issue.lastSeen) : "—"}</Cell>
                <Cell>
                  <Pill tone={status === "open" ? "pending" : status === "resolved" ? "active" : "neutral"}>
                    {status}
                  </Pill>
                </Cell>
                <Cell>
                  <SupportIssueActions issueId={issue.id} status={status} />
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
