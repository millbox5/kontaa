import Link from "next/link";

import { Cell, Empty, Panel, Row, Table } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { day, flag, text } from "@/lib/records";
import { listSchools } from "@/lib/schools";

/**
 * The tenants.
 *
 * Each row is a school the app talks to. Exporting one is the portable, per
 * school backup — the whole-instance zip on the Backups screen is the other one,
 * and this page links to both so an operator does not have to know which is
 * which from memory.
 */
export default async function SchoolsPage() {
  const { pb } = await currentAdmin();
  const schools = await listSchools(pb);

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[28px] font-bold leading-tight text-ink">Schools</h1>
        <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">
          Every tenant on this PocketBase, with the contact details the app keeps
          for them.
        </p>
      </header>

      <Panel title={`${schools.length} school${schools.length === 1 ? "" : "s"}`}>
        {schools.length === 0 ? (
          <Empty>
            No schools yet. The app creates one when a school signs up; if you
            expected rows here, the signup route on the host is not writing them.
          </Empty>
        ) : (
          <Table
            head={[
              "School",
              "Code",
              "Location",
              "Contact",
              "Head teacher",
              "Year",
              "Setup",
              "Created",
              "Data",
            ]}
          >
            {schools.map((school) => {
              const code = text(school, "code") || school.id;
              const location = [
                text(school, "village"),
                text(school, "cell"),
                text(school, "sector"),
                text(school, "district"),
              ]
                .filter(Boolean)
                .join(" · ");
              return (
                <Row key={school.id}>
                  <Cell>
                    <span className="block text-[15px]">{text(school, "name") || "—"}</span>
                    <span className="block text-[13px] text-ink-faint">{text(school, "type")}</span>
                  </Cell>
                  <Cell className="font-mono text-[13px]">{code}</Cell>
                  <Cell className="text-[13px]">{location || "—"}</Cell>
                  <Cell className="text-[13px]">
                    {text(school, "phone") || "—"}
                    {text(school, "email") ? (
                      <span className="block text-ink-faint">{text(school, "email")}</span>
                    ) : null}
                  </Cell>
                  <Cell>{text(school, "head_teacher_name", "headTeacherName") || "—"}</Cell>
                  <Cell>{text(school, "academic_year") || "—"}</Cell>
                  <Cell>
                    <span className="text-[13px]">
                      {flag(school, "is_configured") ? "configured" : "not configured"}
                    </span>
                  </Cell>
                  <Cell className="text-[13px]">{day(school, "created") || "—"}</Cell>
                  <Cell>
                    <span className="flex flex-col gap-1">
                      <Link
                        href={`/accounts?school=${encodeURIComponent(school.id)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Accounts
                      </Link>
                      <a
                        href={`/api/export/school?school=${encodeURIComponent(code)}`}
                        className="text-[13px] text-primary hover:underline"
                      >
                        Export data
                      </a>
                    </span>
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
