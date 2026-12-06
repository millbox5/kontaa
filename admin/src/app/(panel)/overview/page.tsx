import Link from "next/link";
import type { ReactNode } from "react";

import { BentoCard, MagicBento } from "@/components/effects/magic-bento";
import { Icon, type IconName } from "@/components/icons";
import { NetworkLogo, networkLabel } from "@/components/payments/network-logo";
import { Cell, Empty, PageHeader, Panel, Pill, Row, StatCard, Table, pillTone } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import { loadIssues } from "@/lib/issues";
import { needsAttention } from "@/lib/issues-model";
import { call, listServerLicences, type ServerLicence } from "@/lib/licence/server";
import { listPayments, type Payment } from "@/lib/payments/server";
import { type UnknownRecord } from "@/lib/pocketbase";
import { formatMoment, moment, text, withinLastDay } from "@/lib/records";
import { recentActions } from "@/lib/registry";
import { listReleases, type ReleaseListing } from "@/lib/releases/server";
import { listSchools } from "@/lib/schools";

export const metadata = { title: "Overview" };

const money = new Intl.NumberFormat("en-RW");

type Settled<T> = { value?: T; error?: string };

/** Settles a promise into a value or an error message, never a throw. */
async function settle<T>(work: Promise<T>): Promise<Settled<T>> {
  try {
    return { value: await work };
  } catch (error) {
    return { error: error instanceof Error ? error.message : "Unavailable" };
  }
}

/**
 * The first screen: is everything up, how many schools and computers, what
 * came in, and what changed lately. Each source is read on its own, so one
 * service being down never blanks the page.
 */
export default async function OverviewPage() {
  const { pb } = await currentAdmin();
  const server = licenceServerConfigured();

  const [schools, devices, actions, licences, payments, releases, gateway, issues] = await Promise.all([
    settle(listSchools(pb)),
    settle(pb.collection("sync_devices").getList<UnknownRecord>(1, 300, { sort: "-last_seen_at" })),
    settle(recentActions(pb, 8)),
    server ? settle(listServerLicences()) : off<ServerLicence[]>(),
    server ? settle(listPayments()) : off<Payment[]>(),
    server ? settle(listReleases()) : off<ReleaseListing>(),
    server ? settle(call<GatewayState>("/api/v1/payments/plan")) : off<GatewayState>(),
    settle(loadIssues(pb)),
  ]);
  const stuck = (issues.value?.issues ?? []).filter(needsAttention);

  const deviceRows = devices.value?.items ?? [];
  const seenToday = deviceRows.filter((row) => withinLastDay(text(row, "last_seen_at"))).length;

  const licenceRows = licences.value ?? [];
  const paymentRows = payments.value ?? [];
  const { active, soon, seatsUsed, seatsTotal, paidThisMonth } = summarise(
    licenceRows,
    paymentRows,
  );

  const latest = latestVersions(releases.value);

  return (
    <div className="space-y-8">
      <PageHeader
        eyebrow="Control panel"
        title="Overview"
        description="Health of every Kontaa service, what schools are using, and what changed recently."
      />

      <MagicBento columns={4} rowHeight={200} gap={12} radius={20}>
        <StatCard
          label="Schools"
          value={schools.value?.length ?? "—"}
          note={schools.error ?? "Tenants on this PocketBase"}
          icon={<Icon name="schools" />}
        />
        <StatCard
          label="Active licences"
          value={server ? active.length : "—"}
          note={
            !server
              ? "Licensing server not configured"
              : soon.length
                ? `${soon.length} end within 30 days`
                : "None ending within 30 days"
          }
          tone={soon.length ? "warning" : "success"}
          icon={<Icon name="licence" />}
        />
        <StatCard
          label="Seats in use"
          value={server ? `${seatsUsed}/${seatsTotal}` : "—"}
          note={`${seenToday} computer${seenToday === 1 ? "" : "s"} synced in the last day`}
          tone="info"
          icon={<Icon name="devices" />}
        />
        <StatCard
          label="Paid this month"
          value={server ? `${money.format(paidThisMonth)}` : "—"}
          note="RWF through mobile money"
          tone="primary"
          icon={<Icon name="payments" />}
        />
      </MagicBento>

      <Panel
        title={stuck.length ? `Needs attention · ${stuck.length}` : "Needs attention"}
        description="Schools that are stuck right now, found from what the servers see."
        actions={
          <Link href="/issues" className="text-[13px] font-semibold text-primary hover:underline">
            Open the issues board
          </Link>
        }
      >
        {issues.error ? (
          <Empty>{issues.error}</Empty>
        ) : stuck.length === 0 ? (
          <Empty>All clear. Nobody is blocked and no payment is waiting on a school.</Empty>
        ) : (
          <ul className="-mx-5 divide-y divide-divider">
            {stuck.slice(0, 4).map((issue) => (
              <li key={issue.id}>
                <Link
                  href="/issues"
                  className="flex items-center gap-3 px-5 py-3 transition-colors hover:bg-surface-raised/60"
                >
                  <span
                    className={`size-2 shrink-0 rounded-full ${
                      issue.severity === "high" ? "bg-danger" : "bg-warning"
                    }`}
                    aria-hidden
                  />
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[14px] font-semibold text-ink">{issue.title}</span>
                    <span className="block truncate text-[12.5px] text-ink-faint">
                      {issue.schoolName || "Unknown school"}
                      {issue.schoolCode ? ` · ${issue.schoolCode}` : ""}
                    </span>
                  </span>
                  <span className="text-[13px] font-semibold text-primary">Fix</span>
                </Link>
              </li>
            ))}
            {stuck.length > 4 ? (
              <li className="px-5 pt-3 text-[12.5px] text-ink-faint">+{stuck.length - 4} more on the board</li>
            ) : null}
          </ul>
        )}
      </Panel>

      <MagicBento columns={4} rowHeight={200} gap={12} radius={20}>
        <ServiceCard
          icon="server"
          name="PocketBase"
          detail="Sync, accounts and school data"
          state={schools.error ? "down" : "up"}
          note={schools.error ?? `${deviceRows.length} installations registered`}
        />
        <ServiceCard
          icon="licence"
          name="Licensing server"
          detail="Activation codes and seats"
          state={!server ? "off" : licences.error ? "down" : "up"}
          note={!server ? "LICENCE_SERVER_URL not set" : licences.error ?? `${licenceRows.length} licences`}
        />
        <ServiceCard
          icon="payments"
          name="Mobile money"
          detail="InTouchPay gateway"
          state={!gateway.value ? (server ? "down" : "off") : gateway.value.ready ? "up" : "warn"}
          note={
            gateway.value
              ? gateway.value.ready
                ? `Live · ${gateway.value.planName ?? "default plan"}`
                : `Mode “${gateway.value.mode}” — not taking real payments`
              : gateway.error ?? "Unavailable"
          }
          href="/payments"
        />
        <ServiceCard
          icon="releases"
          name="Update server"
          detail="App builds offered to schools"
          state={!releases.value ? (server ? "down" : "off") : latest.length ? "up" : "warn"}
          note={
            releases.value
              ? latest.length
                ? latest.map(([platform, version]) => `${platform} ${version}`).join(" · ")
                : "No builds published"
              : releases.error ?? "Unavailable"
          }
          href="/releases"
        />
      </MagicBento>

      <div className="grid gap-6 xl:grid-cols-[minmax(0,1fr)_380px]">
        <Panel
          title="Recent payments"
          description="The latest licence payments from schools."
          actions={
            <Link href="/payments" className="text-[13px] font-medium text-primary hover:underline">
              View all
            </Link>
          }
        >
          {paymentRows.length === 0 ? (
            <Empty>{server ? "No payments yet." : "The licensing server is not configured."}</Empty>
          ) : (
            <Table head={["School", "Kind", "Months", "Amount", "Status", "When"]}>
              {paymentRows.slice(0, 6).map((p) => (
                <Row key={p.id}>
                  <Cell>
                    <span className="block text-ink">{p.school_name}</span>
                    <span className="block font-mono text-[12px] text-ink-faint">{p.school_code}</span>
                  </Cell>
                  <Cell>
                    <span className="block capitalize text-ink-soft">{p.kind}</span>
                    <span className="mt-1 flex items-center gap-1.5 text-[12px] text-ink-faint">
                      <NetworkLogo phone={p.phone} size={18} />
                      {networkLabel(p.phone)}
                    </span>
                  </Cell>
                  <Cell>{p.months}</Cell>
                  <Cell className="font-medium">{money.format(p.amount)} RWF</Cell>
                  <Cell>
                    <Pill tone={pillTone(p.status)}>{p.status}</Pill>
                  </Cell>
                  <Cell className="text-[12.5px] text-ink-soft">
                    {p.created_at ? formatMoment(p.created_at) : "—"}
                  </Cell>
                </Row>
              ))}
            </Table>
          )}
        </Panel>

        <Panel title="Activity" description="What administrators did here.">
          {actions.value && actions.value.length ? (
            <ol className="relative space-y-4 before:absolute before:inset-y-1 before:left-[7px] before:w-px before:bg-line">
              {actions.value.map((entry) => (
                <li key={entry.id} className="relative pl-6">
                  <span className="absolute left-0 top-1.5 size-[15px] rounded-full bg-surface ring-2 ring-primary/50" />
                  <p className="text-[13px] text-ink">
                    <span className="font-medium">{text(entry, "action").replace(/_/g, " ")}</span>{" "}
                    <span className="text-ink-soft">{text(entry, "target")}</span>
                  </p>
                  <p className="text-[12px] text-ink-faint">
                    {text(entry, "actor")} · {moment(entry, "created") || "—"}
                  </p>
                </li>
              ))}
            </ol>
          ) : (
            <Empty>{actions.error ?? "Nothing recorded yet."}</Empty>
          )}
        </Panel>
      </div>
    </div>
  );
}

/** Numbers that depend on the current time, worked out outside render. */
function summarise(licences: ServerLicence[], payments: Payment[]) {
  const now = Date.now();
  const active = licences.filter((l) => l.status === "active");
  const soon = active.filter((l) => {
    const left = new Date(l.expiresAt).getTime() - now;
    return left > 0 && left < 30 * 86_400_000;
  });
  const monthStart = new Date(now);
  monthStart.setUTCDate(1);
  monthStart.setUTCHours(0, 0, 0, 0);
  return {
    active,
    soon,
    seatsUsed: active.reduce((sum, l) => sum + (l.seatsUsed ?? 0), 0),
    seatsTotal: active.reduce((sum, l) => sum + (l.seats ?? 0), 0),
    paidThisMonth: payments
      .filter((p) => p.status === "paid" && p.paid_at && new Date(p.paid_at) >= monthStart)
      .reduce((sum, p) => sum + p.amount, 0),
  };
}

type GatewayState = { mode: string; ready: boolean; planName?: string };

function off<T>(): Promise<Settled<T>> {
  return Promise.resolve({ error: "Not configured" });
}

function latestVersions(listing?: ReleaseListing): [string, string][] {
  const best = new Map<string, string>();
  for (const release of listing?.releases ?? []) {
    if (release.offered) best.set(release.platform, release.version);
  }
  return [...best.entries()];
}

function ServiceCard({
  icon,
  name,
  detail,
  state,
  note,
  href,
}: {
  icon: IconName;
  name: string;
  detail: string;
  state: "up" | "down" | "warn" | "off";
  note: ReactNode;
  href?: string;
}) {
  const chip = {
    up: { label: "Operational", tone: "active" as const },
    down: { label: "Unreachable", tone: "revoked" as const },
    warn: { label: "Attention", tone: "pending" as const },
    off: { label: "Not set up", tone: "neutral" as const },
  }[state];
  const body = (
    <BentoCard className="h-full rounded-[14px] bg-surface shadow-card ring-1 ring-card-bd transition-colors hover:ring-card-bd-hover">
      <div className="flex h-full flex-col p-5">
        <div className="flex items-start justify-between gap-3">
          <span className="grid size-9 place-items-center rounded-[10px] bg-surface-alt text-ink-soft ring-1 ring-line">
            <Icon name={icon} />
          </span>
          <Pill tone={chip.tone}>{chip.label}</Pill>
        </div>
        <h3 className="mt-4 text-[15px] font-bold text-ink">{name}</h3>
        <p className="text-[12.5px] text-ink-faint">{detail}</p>
        <p className="mt-3 text-[12.5px] text-ink-soft">{note}</p>
      </div>
    </BentoCard>
  );
  return href ? (
    <Link href={href} className="block h-full">
      {body}
    </Link>
  ) : (
    body
  );
}
