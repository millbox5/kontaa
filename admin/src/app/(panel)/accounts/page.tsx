import Link from "next/link";

import { AccessSwitch } from "@/components/accounts/access-actions";
import { Cell, Empty, Input, Notice, PageHeader, Panel, Pill, Row, Table } from "@/components/ui";
import { accessSchools, accessUsers, type AccessSchool, type AccessUser } from "@/lib/access/server";
import { currentAdminAccount } from "@/lib/admin-session";
import { licenceServerConfigured } from "@/lib/env";

/**
 * Who may use the app: every school and account on the Kontaa server, the one
 * the app signs in and syncs against. Pausing or deactivating here is what the
 * app obeys.
 */

function when(iso: string | null): string {
  if (!iso) return "never";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "—";
  return date.toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short", timeZone: "Africa/Kigali" });
}

function userState(user: AccessUser): { tone: "active" | "revoked" | "pending" | "neutral"; label: string } {
  if (user.schoolDeactivated) return { tone: "pending", label: "school paused" };
  if (user.deactivated) return { tone: "revoked", label: "deactivated" };
  if (user.status !== "active" || !user.isActive) return { tone: "neutral", label: user.status || "inactive" };
  return { tone: "active", label: "active" };
}

function chip(active: boolean): string {
  return `rounded-full px-3 py-1 text-[13px] font-medium ring-1 transition-colors ${
    active ? "bg-primary/15 text-primary ring-primary/30" : "text-ink-soft ring-line hover:bg-surface-alt hover:text-ink"
  }`;
}

export default async function AccountsPage({
  searchParams,
}: {
  searchParams: Promise<{ school?: string; q?: string }>;
}) {
  await currentAdminAccount();
  const { school: wanted = "", q = "" } = await searchParams;
  const enabled = licenceServerConfigured();

  let schools: AccessSchool[] = [];
  let users: AccessUser[] = [];
  let error = "";
  if (enabled) {
    try {
      [schools, users] = await Promise.all([
        accessSchools(),
        accessUsers({ school: wanted || undefined, q: q.trim() || undefined }),
      ]);
    } catch (cause) {
      error = cause instanceof Error ? cause.message : "The Kontaa server could not be read.";
    }
  }
  const paused = schools.filter((school) => school.deactivated).length;
  const shownSchools = wanted ? schools.filter((school) => school.code === wanted) : schools;

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Schools"
        title="Accounts & access"
        description="Every school and person on the Kontaa server. Pause a whole school or deactivate one person: their app locks within two minutes of being online, stays locked offline, and syncing stops. Data is never deleted, and restoring is one click."
      />
      {!enabled ? (
        <Notice tone="error">Set LICENCE_SERVER_URL to the Python backend to manage access.</Notice>
      ) : null}
      {error ? <Notice tone="error">{error}</Notice> : null}

      {enabled && !error ? (
        <>
          <Panel
            title={`${schools.length} school${schools.length === 1 ? "" : "s"}${paused ? ` · ${paused} paused` : ""}`}
            description="Pausing a school locks every account on every one of its computers."
          >
            {shownSchools.length === 0 ? (
              <Empty>No schools on the server yet. A school appears here once it signs up from the app.</Empty>
            ) : (
              <Table head={["School", "Accounts", "Last sign-in", "Access", ""]}>
                {shownSchools.map((school) => (
                  <Row key={school.code}>
                    <Cell>
                      <Link href={`/accounts?school=${encodeURIComponent(school.code)}`} className="block text-[14.5px] font-medium text-ink hover:text-primary">
                        {school.name}
                      </Link>
                      <span className="block font-mono text-[12px] text-ink-faint">{school.code}</span>
                    </Cell>
                    <Cell className="text-[13px]">
                      {school.activeUsers} active of {school.users}
                    </Cell>
                    <Cell className="text-[13px]">{when(school.lastLoginAt)}</Cell>
                    <Cell>
                      {school.deactivated ? (
                        <span className="flex flex-col gap-0.5">
                          <Pill tone="pending">paused</Pill>
                          <span className="text-[11.5px] text-ink-faint">since {when(school.deactivatedAt)}</span>
                        </span>
                      ) : (
                        <Pill tone="active">active</Pill>
                      )}
                    </Cell>
                    <Cell>
                      <AccessSwitch
                        kind="school"
                        target={school.code}
                        label={school.name}
                        confirmText={school.code}
                        blocked={school.deactivated}
                      />
                    </Cell>
                  </Row>
                ))}
              </Table>
            )}
          </Panel>

          <Panel
            title={`${users.length} account${users.length === 1 ? "" : "s"}${users.length >= 500 ? " (first 500)" : ""}`}
            description="Deactivating locks only that person; everyone else at the school keeps working."
          >
            <form className="mb-4 flex flex-wrap items-center gap-2" action="/accounts">
              {wanted ? <input type="hidden" name="school" value={wanted} /> : null}
              <Input name="q" defaultValue={q} placeholder="Search name, email or username" className="max-w-[320px]" />
              <button type="submit" className="min-h-[40px] rounded-[10px] bg-surface-alt px-4 text-[14px] font-semibold text-ink ring-1 ring-line hover:bg-surface-raised">
                Search
              </button>
              {q || wanted ? (
                <Link href="/accounts" className="text-[13px] text-ink-soft hover:text-ink">
                  Clear
                </Link>
              ) : null}
            </form>
            <nav className="mb-4 flex flex-wrap gap-2">
              <Link href={q ? `/accounts?q=${encodeURIComponent(q)}` : "/accounts"} className={chip(!wanted)}>
                All schools
              </Link>
              {schools.map((school) => (
                <Link
                  key={school.code}
                  href={`/accounts?school=${encodeURIComponent(school.code)}${q ? `&q=${encodeURIComponent(q)}` : ""}`}
                  className={chip(wanted === school.code)}
                >
                  {school.name}
                  {school.deactivated ? " · paused" : ""}
                </Link>
              ))}
            </nav>
            {users.length === 0 ? (
              <Empty>No accounts match. People are added from inside the app by a school admin.</Empty>
            ) : (
              <Table head={["Account", "School", "Role", "Access", "Last sign-in", ""]}>
                {users.map((user) => {
                  const state = userState(user);
                  return (
                    <Row key={user.id}>
                      <Cell>
                        <span className="block text-[14.5px] text-ink">{user.fullName || user.username || "—"}</span>
                        <span className="block text-[12.5px] text-ink-faint">{user.email || user.username}</span>
                      </Cell>
                      <Cell className="text-[13px]">{user.schoolName || "—"}</Cell>
                      <Cell className="text-[12.5px] uppercase tracking-wide">{user.role.replace(/_/g, " ") || "—"}</Cell>
                      <Cell>
                        <Pill tone={state.tone}>{state.label}</Pill>
                      </Cell>
                      <Cell className="text-[13px]">{when(user.lastLoginAt)}</Cell>
                      <Cell>
                        <AccessSwitch
                          kind="user"
                          target={user.id}
                          label={user.fullName || user.email || user.username}
                          confirmText={user.email || user.username || user.id}
                          school={user.school}
                          blocked={user.deactivated}
                        />
                      </Cell>
                    </Row>
                  );
                })}
              </Table>
            )}
          </Panel>
        </>
      ) : null}
    </div>
  );
}
