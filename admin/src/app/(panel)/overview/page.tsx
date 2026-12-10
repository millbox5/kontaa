import { Database, School, ShieldCheck, Users } from "lucide-react";

import { Icon } from "@/components/icons";
import { Empty, PageHeader, Panel, Row, StatCard, Table, Cell } from "@/components/ui";
import { currentAdminAccount, currentAdminToken } from "@/lib/admin-session";
import { backendAdminRequest } from "@/lib/admin-backend";

export const metadata = { title: "Overview" };

interface OverviewData {
  counts: {
    schools: number;
    schoolUsers: number;
    syncedRecords: number;
    adminUsers: number;
    activeLicences: number;
  };
  recentActivity: { action: string; target: string; detail: string; at: string }[];
}

export default async function OverviewPage() {
  const account = await currentAdminAccount();
  const { token } = await currentAdminToken();
  const result = await backendAdminRequest("/api/v1/admin/overview", {
    token,
  });
  const data = result.data as OverviewData;

  return (
    <div className="space-y-7">
      <PageHeader
        eyebrow="Control panel"
        title="Overview"
        description={`Signed in as ${account.email}. Admin data and authentication are served by the Python/MySQL backend.`}
      />
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-5">
        <StatCard label="Schools" value={data.counts.schools} tone="green" icon={<School size={16} />} />
        <StatCard label="Active school users" value={data.counts.schoolUsers} tone="blue" icon={<Users size={16} />} />
        <StatCard label="Synced records" value={data.counts.syncedRecords} tone="purple" icon={<Database size={16} />} />
        <StatCard label="Admin team" value={data.counts.adminUsers} tone="primary" icon={<ShieldCheck size={16} />} />
        <StatCard label="Active licences" value={data.counts.activeLicences} tone="orange" icon={<Icon name="licence" />} />
      </div>
      <Panel title="Recent Admin activity" description="Actions recorded by the MySQL-backed control panel.">
        {data.recentActivity.length ? (
          <Table head={["Action", "Target", "Details", "When"]}>
            {data.recentActivity.map((item, index) => (
              <Row key={`${item.action}-${item.at}-${index}`}>
                <Cell className="font-medium capitalize">{item.action.replaceAll(".", " ")}</Cell>
                <Cell>{item.target || "—"}</Cell>
                <Cell>{item.detail || "—"}</Cell>
                <Cell>{new Date(item.at).toLocaleString()}</Cell>
              </Row>
            ))}
          </Table>
        ) : (
          <Empty>No Admin activity has been recorded yet.</Empty>
        )}
      </Panel>
    </div>
  );
}
