import Link from "next/link";

import { Cell, Empty, PageHeader, Panel, Pill, Row, Table, pillTone } from "@/components/ui";
import { currentAdminAccount } from "@/lib/admin-session";
import { accessSchools } from "@/lib/access/server";
import { formatMoment, text } from "@/lib/records";

export default async function SchoolsPage() {
  const account = await currentAdminAccount();
  const schools = await accessSchools();
  const canExport =
    account.isOwner ||
    account.permissions.includes("*") ||
    account.permissions.includes("backups.manage");

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Schools"
        title="School profiles"
        description="School records synchronized to the Python backend. Manage access from Accounts and licence seats from Licences."
      />
      <Panel title={`${schools.length} school${schools.length === 1 ? "" : "s"}`}>
        {schools.length === 0 ? (
          <Empty>No school profiles have synced to the backend yet.</Empty>
        ) : (
          <Table head={["School", "Code", "Location", "Contact", "Users", "Access", "Last login", ""]}>
            {schools.map((school) => {
              const profile = school.profile ?? {};
              const location = [
                text(profile, "village"),
                text(profile, "cell"),
                text(profile, "sector"),
                text(profile, "district"),
              ].filter(Boolean).join(" · ");
              return (
                <Row key={school.code}>
                  <Cell>
                    <span className="block text-[15px]">{school.name}</span>
                    <span className="block text-[12px] text-ink-faint">{text(profile, "type")}</span>
                  </Cell>
                  <Cell className="font-mono text-[13px]">{school.code}</Cell>
                  <Cell className="text-[13px]">{location || "—"}</Cell>
                  <Cell className="text-[13px]">
                    {text(profile, "phone") || "—"}
                    {text(profile, "email") ? (
                      <span className="block text-ink-faint">{text(profile, "email")}</span>
                    ) : null}
                  </Cell>
                  <Cell>{school.users}</Cell>
                  <Cell>
                    <Pill tone={pillTone(school.deactivated ? "suspended" : "active")}>
                      {school.deactivated ? "paused" : "active"}
                    </Pill>
                  </Cell>
                  <Cell className="text-[13px]">
                    {school.lastLoginAt ? formatMoment(school.lastLoginAt) : "—"}
                  </Cell>
                  <Cell>
                    <Link
                      href={`/accounts?school=${encodeURIComponent(school.code)}`}
                      className="text-[13px] text-primary hover:underline"
                    >
                      Accounts
                    </Link>
                    {canExport ? (
                      <Link
                        href={`/api/export/school?school=${encodeURIComponent(school.code)}`}
                        className="ml-3 text-[13px] text-primary hover:underline"
                      >
                        Export
                      </Link>
                    ) : null}
                  </Cell>
                </Row>
              );
            })}
          </Table>
        )}
      </Panel>
    </div>
  );
}
