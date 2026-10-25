import Link from "next/link";

import { AccountActions } from "@/components/accounts/account-actions";
import { Cell, Empty, Panel, Pill, Row, Table, pillTone } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { pbFilter, type UnknownRecord } from "@/lib/pocketbase";
import { moment, text } from "@/lib/records";
import { listSchools } from "@/lib/schools";

/**
 * Every account, with the two things an operator actually needs to do: stop one
 * from syncing, or remove it.
 *
 * The list is per school because that is how a call arrives — "the bursar at
 * GS Kigarama cannot sign in" — and the guard the route applies (a school's last
 * active admin cannot be switched off) only makes sense once the school is
 * named.
 */
export default async function AccountsPage({
  searchParams,
}: {
  searchParams: Promise<{ school?: string }>;
}) {
  const { school: wanted } = await searchParams;
  const { pb } = await currentAdmin();

  const [schools, list] = await Promise.all([
    listSchools(pb),
    pb.collection("users").getList<UnknownRecord>(1, 300, {
      filter: wanted ? pbFilter("school", wanted) : "",
      sort: "created",
    }),
  ]);

  const names = new Map(schools.map((school) => [school.id, text(school, "name") || text(school, "code")]));

  return (
    <div className="space-y-6">
      <header>
        <h1 className="text-[32px] font-bold leading-tight">Accounts</h1>
        <p className="mt-1 max-w-prose text-[15px] text-ink-soft">
          The people who sign in to the app. These are not the panel&apos;s own
          accounts, which live in PocketBase&apos;s superuser list and are never
          touched from here.
        </p>
      </header>

      <nav className="flex flex-wrap gap-2 text-[15px]">
        <Link
          href="/accounts"
          className={`border px-3 py-1 ${wanted ? "border-line text-ink-soft" : "border-primary bg-primary text-white"}`}
        >
          All schools
        </Link>
        {schools.map((school) => {
          const active = wanted === school.id;
          return (
            <Link
              key={school.id}
              href={`/accounts?school=${encodeURIComponent(school.id)}`}
              className={`border px-3 py-1 ${active ? "border-primary bg-primary text-white" : "border-line hover:border-primary"}`}
            >
              {text(school, "name") || text(school, "code") || school.id}
            </Link>
          );
        })}
      </nav>

      <Panel
        title={`${list.items.length} account${list.items.length === 1 ? "" : "s"}`}
        description="Disabling stops a person from syncing on their next call and is reversible. Deleting is not, so it asks for the username typed out."
      >
        {list.items.length === 0 ? (
          <Empty>
            No accounts match this filter. A school signs its users in from the
            app; this panel does not create them.
          </Empty>
        ) : (
          <Table head={["Account", "School", "Role", "Status", "Last seen", ""]}>
            {list.items.map((user) => {
              const status = text(user, "status") || "active";
              return (
                <Row key={user.id}>
                  <Cell>
                    <span className="block text-[15px]">
                      {text(user, "full_name", "name", "username") || "—"}
                    </span>
                    <span className="block text-[13px] text-ink-faint">
                      {text(user, "username") || text(user, "email")}
                    </span>
                  </Cell>
                  <Cell className="text-[13px]">
                    {names.get(text(user, "school")) || "—"}
                  </Cell>
                  <Cell className="text-[13px] uppercase tracking-wide">
                    {text(user, "role") || "—"}
                  </Cell>
                  <Cell>
                    <Pill tone={pillTone(status)}>{status}</Pill>
                  </Cell>
                  <Cell className="text-[13px]">
                    {moment(user, "last_login_at") || "never"}
                  </Cell>
                  <Cell>
                    <AccountActions
                      id={user.id}
                      name={text(user, "username") || text(user, "email") || user.id}
                      status={status}
                      role={text(user, "role")}
                    />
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
