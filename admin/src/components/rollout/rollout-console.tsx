"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";

import { CopyButton } from "@/components/copy-button";
import { PlatformIcon, type DevicePlatform } from "@/components/platform-icon";
import { Button, Empty, Field, Input, Notice, Panel, Select } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import type {
  RolloutAgent,
  RolloutEvent,
  RolloutLink,
  RolloutOverview,
  RolloutRun,
  RolloutSnapshot,
  RunStatus,
} from "@/lib/fleet/server";

const POLL_MS = 3000;
const LOG_POLL_MS = 2000;

/** The banner the CLI prints, so the page and the terminal look alike. */
const LOGO = [
  "██╗  ██╗ ██████╗ ███╗   ██╗████████╗ █████╗  █████╗ ",
  "██║ ██╔╝██╔═══██╗████╗  ██║╚══██╔══╝██╔══██╗██╔══██╗",
  "█████╔╝ ██║   ██║██╔██╗ ██║   ██║   ███████║███████║",
  "██╔═██╗ ██║   ██║██║╚██╗██║   ██║   ██╔══██║██╔══██║",
  "██║  ██╗╚██████╔╝██║ ╚████║   ██║   ██║  ██║██║  ██║",
  "╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═══╝   ╚═╝   ╚═╝  ╚═╝╚═╝  ╚═╝",
].join("\n");

const STEPS: { key: string; label: string }[] = [
  { key: "inspect", label: "Inspect" },
  { key: "close", label: "Close app" },
  { key: "backup", label: "Backup" },
  { key: "sync", label: "Sync" },
  { key: "update", label: "Update" },
  { key: "done", label: "Done" },
];

const STATUS_STYLE: Record<RunStatus, { label: string; chip: string; dot: string }> = {
  running: { label: "Running", chip: "bg-primary/12 text-primary ring-primary/25", dot: "bg-primary animate-pulse" },
  succeeded: { label: "Done", chip: "bg-success/12 text-success ring-success/25", dot: "bg-success" },
  warning: { label: "Done with warnings", chip: "bg-warning/12 text-warning ring-warning/25", dot: "bg-warning" },
  failed: { label: "Failed", chip: "bg-danger/12 text-danger ring-danger/25", dot: "bg-danger" },
  lost: { label: "Lost contact", chip: "bg-surface-alt text-ink-soft ring-line", dot: "bg-ink-faint" },
};

const LEVEL_STYLE: Record<RolloutEvent["level"], { mark: string; colour: string }> = {
  info: { mark: "•", colour: "text-[#9fb39a]" },
  ok: { mark: "✔", colour: "text-[#72BA1D]" },
  warn: { mark: "▲", colour: "text-[#E0A11B]" },
  error: { mark: "✖", colour: "text-[#ff6b6b]" },
};

function platformOf(os: string): DevicePlatform {
  return os === "windows" || os === "linux" || os === "macos" ? os : "unknown";
}

function ago(iso: string | null, now: number): string {
  if (!iso) return "";
  const seconds = Math.max(0, Math.round((now - new Date(iso).getTime()) / 1000));
  if (seconds < 60) return `${seconds}s ago`;
  if (seconds < 3600) return `${Math.floor(seconds / 60)}m ago`;
  if (seconds < 86400) return `${Math.floor(seconds / 3600)}h ago`;
  return new Date(iso).toLocaleDateString();
}

function clock(iso: string): string {
  return new Date(iso).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
}

function StatusChip({ status }: { status: RunStatus }) {
  const style = STATUS_STYLE[status];
  return (
    <span
      className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-full px-2.5 py-0.5 text-[12px] font-medium ring-1 ${style.chip}`}
    >
      <span className={`size-1.5 rounded-full ${style.dot}`} aria-hidden />
      {style.label}
    </span>
  );
}

// --------------------------------------------------------------------------- //
// Console
// --------------------------------------------------------------------------- //

export function RolloutConsole({ initial }: { initial: RolloutOverview }) {
  const [overview, setOverview] = useState(initial);
  const [error, setError] = useState("");
  const [fresh, setFresh] = useState<string | null>(null);
  const [openRun, setOpenRun] = useState<string | null>(null);
  const [now, setNow] = useState(() => Date.now());

  const refresh = useCallback(async () => {
    try {
      setOverview(await api<RolloutOverview>("/api/fleet"));
      setError("");
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The live view could not be refreshed.");
    }
    setNow(Date.now());
  }, []);

  useEffect(() => {
    const timer = setInterval(() => {
      if (!document.hidden) void refresh();
    }, POLL_MS);
    return () => clearInterval(timer);
  }, [refresh]);

  const runs = overview.runs;
  const today = runs.filter((r) => now - new Date(r.startedAt).getTime() < 86_400_000);
  const running = runs.filter((r) => r.status === "running").length;
  const done = today.filter((r) => r.status === "succeeded").length;
  const attention = today.filter((r) => ["warning", "failed", "lost"].includes(r.status)).length;
  const synced = today.reduce(
    (sum, r) => sum + r.snapshots.reduce((s, snap) => s + (snap.replay?.accepted ?? 0), 0),
    0,
  );

  return (
    <div className="space-y-6">
      <section className="overflow-hidden rounded-[14px] bg-[#0b0f0a] shadow-card ring-1 ring-[#72BA1D]/25">
        <div className="flex items-center gap-1.5 border-b border-white/[0.06] px-4 py-2.5">
          <span className="size-2.5 rounded-full bg-[#ff5f57]" />
          <span className="size-2.5 rounded-full bg-[#febc2e]" />
          <span className="size-2.5 rounded-full bg-[#28c840]" />
          <span className="ml-3 font-mono text-[11.5px] text-white/40">kontaa — rollout CLI</span>
        </div>
        <div className="grid gap-6 p-5 lg:grid-cols-[auto_1fr] lg:items-center">
          <pre
            aria-label="Kontaa"
            className="overflow-x-auto font-mono text-[9px] leading-[1.15] text-[#72BA1D] sm:text-[11px]"
          >
            {LOGO}
          </pre>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <Stat label="Running now" value={running} accent="text-[#72BA1D]" pulse={running > 0} />
            <Stat label="Finished today" value={done} accent="text-white" />
            <Stat label="Need a look" value={attention} accent={attention ? "text-[#E0A11B]" : "text-white"} />
            <Stat label="Changes synced today" value={synced} accent="text-white" />
          </div>
        </div>
      </section>

      {error ? <Notice tone="error">{error}</Notice> : null}

      <div className="grid gap-6 xl:grid-cols-[minmax(0,420px)_minmax(0,1fr)]">
        <Panel
          title="New command"
          description="Make a command for one school's IT person. They paste it into any terminal; you watch each computer here."
        >
          <NewCommandForm
            onCreated={(link) => {
              setOverview((o) => ({ ...o, links: [link, ...o.links] }));
              setFresh(link.code);
            }}
          />
        </Panel>

        <Panel
          title="Commands"
          description="Each command works until it expires or you switch it off. Running it twice on a computer is safe."
        >
          <LinkList
            links={overview.links}
            fresh={fresh}
            onChanged={(link) =>
              setOverview((o) => ({ ...o, links: o.links.map((l) => (l.code === link.code ? link : l)) }))
            }
          />
        </Panel>
      </div>

      <Panel
        title="Computers"
        description="Every computer that ran a command, newest first. Updates live; click one for its full log."
      >
        {runs.length === 0 ? (
          <Empty>No computer has run a command yet. Copy one above and paste it into a terminal.</Empty>
        ) : (
          <ul className="space-y-2.5">
            {runs.map((run) => (
              <li key={run.id}>
                <RunCard
                  run={run}
                  now={now}
                  open={openRun === run.id}
                  onToggle={() => setOpenRun((current) => (current === run.id ? null : run.id))}
                  label={overview.links.find((l) => l.code === run.linkCode)?.label ?? ""}
                />
              </li>
            ))}
          </ul>
        )}
      </Panel>

      <Panel
        title="Update agents"
        description="Computers with the auto-update service installed. Each reports hourly and auto-installs new builds."
      >
        <AgentTable agents={overview.agents ?? []} now={now} />
      </Panel>
    </div>
  );
}

function Stat({
  label,
  value,
  accent,
  pulse = false,
}: {
  label: string;
  value: number;
  accent: string;
  pulse?: boolean;
}) {
  return (
    <div className="rounded-[12px] bg-white/[0.04] px-4 py-3 ring-1 ring-white/[0.06]">
      <p className="flex items-center gap-1.5 font-mono text-[10.5px] uppercase tracking-[0.12em] text-white/45">
        {pulse ? <span className="size-1.5 animate-pulse rounded-full bg-[#72BA1D]" aria-hidden /> : null}
        {label}
      </p>
      <p className={`mt-1 font-mono text-[26px] font-bold leading-none ${accent}`}>{value}</p>
    </div>
  );
}

// --------------------------------------------------------------------------- //
// Creating and listing commands
// --------------------------------------------------------------------------- //

function NewCommandForm({ onCreated }: { onCreated: (link: RolloutLink) => void }) {
  const [label, setLabel] = useState("");
  const [schoolCode, setSchoolCode] = useState("");
  const [expiresDays, setExpiresDays] = useState("7");
  const [sync, setSync] = useState(true);
  const [update, setUpdate] = useState(true);
  const [relaunch, setRelaunch] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!sync && !update) {
      setError("A command must sync data, update the app, or both.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const link = await api<RolloutLink>("/api/fleet", {
        body: {
          action: "create",
          label,
          schoolCode,
          expiresDays: Number(expiresDays),
          sync,
          update,
          relaunch,
        },
      });
      onCreated(link);
      setLabel("");
      setSchoolCode("");
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The command could not be created.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="space-y-4">
      <Field label="Label" hint="So you recognise it later, e.g. “GS Kigali – office PCs”.">
        <Input value={label} onChange={(e) => setLabel(e.target.value)} maxLength={120} placeholder="GS Kigali – office PCs" />
      </Field>
      <Field
        label="School code (optional)"
        hint="When set, only that school's databases are synced; others are kept on the server but not synced."
      >
        <Input value={schoolCode} onChange={(e) => setSchoolCode(e.target.value)} maxLength={64} placeholder="Any school" />
      </Field>
      <Field label="Works for">
        <Select value={expiresDays} onChange={(e) => setExpiresDays(e.target.value)}>
          <option value="1">1 day</option>
          <option value="7">7 days</option>
          <option value="30">30 days</option>
          <option value="90">90 days</option>
          <option value="0">Until switched off</option>
        </Select>
      </Field>
      <fieldset className="space-y-2.5 rounded-[12px] bg-surface-alt p-3.5 ring-1 ring-line">
        <legend className="sr-only">What the command does</legend>
        <Toggle checked={sync} onChange={setSync} title="Sync existing data first" hint="Back up locally, then send every database so unsynced changes reach the cloud." />
        <Toggle checked={update} onChange={setUpdate} title="Install the newest build" hint="Downloads, checks the SHA-256 and swaps the app folder, with rollback." />
        <Toggle checked={relaunch} onChange={setRelaunch} title="Reopen Kontaa afterwards" hint="Only if it was open when the command started." />
      </fieldset>
      {error ? <Notice tone="error">{error}</Notice> : null}
      <Button tone="primary" type="submit" disabled={busy} className="w-full">
        {busy ? "Creating…" : "Create command"}
      </Button>
    </form>
  );
}

function Toggle({
  checked,
  onChange,
  title,
  hint,
}: {
  checked: boolean;
  onChange: (value: boolean) => void;
  title: string;
  hint: string;
}) {
  return (
    <label className="flex cursor-pointer items-start gap-3">
      <input
        type="checkbox"
        checked={checked}
        onChange={(e) => onChange(e.target.checked)}
        className="mt-0.5"
      />
      <span>
        <span className="block text-[13.5px] font-medium text-ink">{title}</span>
        <span className="block text-[12px] text-ink-soft">{hint}</span>
      </span>
    </label>
  );
}

type OsTab = "windows" | "linux" | "linuxAllUsers";

const OS_TABS: { key: OsTab; label: string; hint: string }[] = [
  { key: "windows", label: "Windows", hint: "Paste into cmd, PowerShell or Windows Terminal (Windows 7 and later). Use an Administrator window to cover every user on the PC." },
  { key: "linux", label: "Linux", hint: "Paste into a terminal as the person who uses Kontaa." },
  { key: "linuxAllUsers", label: "Linux (all users)", hint: "Asks for the administrator password, then covers every account on the computer." },
];

function LinkList({
  links,
  fresh,
  onChanged,
}: {
  links: RolloutLink[];
  fresh: string | null;
  onChanged: (link: RolloutLink) => void;
}) {
  if (links.length === 0) {
    return <Empty>No commands yet. Create one to get a line to paste.</Empty>;
  }
  return (
    <ul className="space-y-3">
      {links.map((link) => (
        <li key={link.code}>
          <LinkCard link={link} highlight={link.code === fresh} onChanged={onChanged} />
        </li>
      ))}
    </ul>
  );
}

function LinkCard({
  link,
  highlight,
  onChanged,
}: {
  link: RolloutLink;
  highlight: boolean;
  onChanged: (link: RolloutLink) => void;
}) {
  const [tab, setTab] = useState<OsTab>("windows");
  const [expanded, setExpanded] = useState(highlight || link.state === "active");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const active = link.state === "active";
  const command = link.commands[tab];
  const does = [link.sync && "sync", link.update && "update", link.relaunch && "reopen"].filter(Boolean).join(" · ");

  async function revoke() {
    if (!window.confirm(`Switch off “${link.label || link.code}”? Computers that have not run it yet will be refused.`)) return;
    setBusy(true);
    setError("");
    try {
      onChanged(await api<RolloutLink>("/api/fleet", { body: { action: "revoke", code: link.code } }));
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The command could not be switched off.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <article
      className={`rounded-[12px] bg-surface-alt p-4 ring-1 transition-shadow ${
        highlight ? "ring-2 ring-[#72BA1D]/70" : "ring-line"
      } ${active ? "" : "opacity-70"}`}
    >
      <header className="flex flex-wrap items-center justify-between gap-2">
        <button type="button" onClick={() => setExpanded((v) => !v)} className="min-w-0 text-left">
          <p className="truncate text-[14px] font-semibold text-ink">{link.label || "Untitled command"}</p>
          <p className="mt-0.5 text-[12px] text-ink-soft">
            {link.schoolCode ? `School ${link.schoolCode}` : "Any school"} · {does} · {link.runs} computer
            {link.runs === 1 ? "" : "s"}
            {link.expiresAt && active ? ` · until ${new Date(link.expiresAt).toLocaleDateString()}` : ""}
          </p>
        </button>
        <div className="flex items-center gap-2">
          <span
            className={`rounded-full px-2.5 py-0.5 text-[12px] font-medium capitalize ring-1 ${
              active ? "bg-success/12 text-success ring-success/25" : "bg-danger/12 text-danger ring-danger/25"
            }`}
          >
            {link.state}
          </span>
          {active ? (
            <Button tone="quiet" onClick={revoke} disabled={busy} className="min-h-[32px] px-2.5 text-[12.5px]">
              Switch off
            </Button>
          ) : null}
        </div>
      </header>

      {expanded && active ? (
        <div className="mt-3">
          <div role="tablist" className="flex flex-wrap gap-1">
            {OS_TABS.map((t) => (
              <button
                key={t.key}
                role="tab"
                type="button"
                aria-selected={tab === t.key}
                onClick={() => setTab(t.key)}
                className={`rounded-[8px] px-3 py-1.5 text-[12.5px] font-medium transition-colors ${
                  tab === t.key ? "bg-[#0b0f0a] text-[#72BA1D]" : "text-ink-soft hover:bg-surface-raised hover:text-ink"
                }`}
              >
                {t.label}
              </button>
            ))}
          </div>
          <div className="mt-2 rounded-[10px] bg-[#0b0f0a] p-3 ring-1 ring-white/[0.06]">
            <code className="block break-all font-mono text-[12px] leading-relaxed text-[#cfe8b4]">
              <span className="select-none text-[#72BA1D]">{tab === "windows" ? "> " : "$ "}</span>
              {command}
            </code>
          </div>
          <div className="mt-2 flex flex-wrap items-center justify-between gap-2">
            <p className="max-w-prose text-[12px] text-ink-soft">{OS_TABS.find((t) => t.key === tab)?.hint}</p>
            <CopyButton text={command} label="Copy command" />
          </div>
        </div>
      ) : null}
      {error ? <p className="mt-2 text-[12px] text-danger">{error}</p> : null}
    </article>
  );
}

// --------------------------------------------------------------------------- //
// Runs
// --------------------------------------------------------------------------- //

function stepIndex(step: string): number {
  if (step === "failed" || step === "cancelled") return -1;
  const index = STEPS.findIndex((s) => s.key === step);
  return index === -1 ? 0 : index;
}

function RunCard({
  run,
  now,
  open,
  onToggle,
  label,
}: {
  run: RolloutRun;
  now: number;
  open: boolean;
  onToggle: () => void;
  label: string;
}) {
  const current = stepIndex(run.step);
  const finished = run.status !== "running" && run.status !== "lost";
  const barColour =
    run.status === "failed" ? "bg-danger" : run.status === "warning" ? "bg-warning" : "bg-[#72BA1D]";
  const versions =
    run.appVersionAfter && run.appVersionAfter !== run.appVersionBefore
      ? `${run.appVersionBefore || "none"} → ${run.appVersionAfter}`
      : run.appVersionAfter || run.appVersionBefore || "not installed";

  return (
    <article className="rounded-[12px] bg-surface-alt ring-1 ring-line">
      <button
        type="button"
        onClick={onToggle}
        aria-expanded={open}
        className="grid w-full gap-3 p-4 text-left md:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1.6fr)_auto] md:items-center"
      >
        <div className="flex min-w-0 items-center gap-3">
          <PlatformIcon platform={platformOf(run.os)} />
          <div className="min-w-0">
            <p className="truncate text-[14px] font-semibold text-ink">{run.hostname || "Unnamed computer"}</p>
            <p className="truncate text-[12px] text-ink-soft">
              {run.username}
              {run.isAdmin ? " · admin" : ""} · {run.osVersion || run.os}
            </p>
          </div>
        </div>
        <div className="min-w-0 text-[12.5px]">
          <p className="truncate font-medium text-ink">{run.schoolCode || label || "—"}</p>
          <p className="truncate font-mono text-[12px] text-ink-soft">{versions}</p>
        </div>
        <div className="min-w-0">
          <div className="flex items-center gap-1" aria-hidden>
            {STEPS.map((s, i) => (
              <span
                key={s.key}
                title={s.label}
                className={`h-1.5 flex-1 rounded-full ${
                  current === -1
                    ? "bg-danger/40"
                    : i < current || (finished && i <= current)
                      ? barColour
                      : i === current
                        ? `${barColour} animate-pulse`
                        : "bg-line"
                }`}
              />
            ))}
          </div>
          <p className="mt-1.5 truncate text-[12px] text-ink-soft" title={run.message}>
            {run.message || "Starting…"}
          </p>
        </div>
        <div className="flex items-center gap-3 md:justify-end">
          <StatusChip status={run.status} />
          <span className="whitespace-nowrap text-[11.5px] text-ink-faint">{ago(run.updatedAt, now)}</span>
        </div>
      </button>
      {open ? <RunDetail run={run} /> : null}
    </article>
  );
}

function RunDetail({ run }: { run: RolloutRun }) {
  const [events, setEvents] = useState<RolloutEvent[]>([]);
  const [error, setError] = useState("");
  const lastId = useRef(0);
  const logRef = useRef<HTMLDivElement>(null);
  const live = run.status === "running";

  const load = useCallback(async () => {
    try {
      const detail = await api<RolloutRun & { events: RolloutEvent[] }>(
        `/api/fleet?run=${encodeURIComponent(run.id)}&after=${lastId.current}`,
      );
      if (detail.events.length) {
        lastId.current = detail.events[detail.events.length - 1].id;
        setEvents((current) => [...current, ...detail.events]);
      }
      setError("");
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The log could not be read.");
    }
  }, [run.id]);

  useEffect(() => {
    void load();
    if (!live) return;
    const timer = setInterval(() => void load(), LOG_POLL_MS);
    return () => clearInterval(timer);
  }, [load, live]);

  useEffect(() => {
    logRef.current?.scrollTo({ top: logRef.current.scrollHeight });
  }, [events.length]);

  return (
    <div className="grid gap-4 border-t border-divider p-4 lg:grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)]">
      <div
        ref={logRef}
        className="max-h-[360px] overflow-y-auto rounded-[10px] bg-[#0b0f0a] p-3.5 font-mono text-[12px] leading-relaxed ring-1 ring-white/[0.06]"
      >
        {events.length === 0 ? <p className="text-white/40">Waiting for the first line…</p> : null}
        {events.map((e) => {
          const style = LEVEL_STYLE[e.level] ?? LEVEL_STYLE.info;
          return (
            <p key={e.id} className="flex gap-2">
              <span className="shrink-0 text-white/30">{clock(e.at)}</span>
              <span className={`shrink-0 ${style.colour}`}>{style.mark}</span>
              <span className="shrink-0 text-white/40">{e.step.padEnd(7, " ")}</span>
              <span className={e.level === "info" ? "text-[#d7e6cf]" : style.colour}>{e.message}</span>
            </p>
          );
        })}
        {live ? <p className="mt-1 animate-pulse text-[#72BA1D]">▍</p> : null}
        {error ? <p className="mt-2 text-[#ff6b6b]">{error}</p> : null}
      </div>

      <div className="space-y-3">
        <dl className="rounded-[10px] bg-surface p-3.5 text-[12.5px] ring-1 ring-line">
          <Fact label="Run">{run.id}</Fact>
          <Fact label="Install folder">{run.installDir || "—"}</Fact>
          <Fact label="Latest build">{run.latestVersion || "none published"}</Fact>
          <Fact label="Address">{run.ip || "—"}</Fact>
          <Fact label="Started">{new Date(run.startedAt).toLocaleString()}</Fact>
        </dl>
        {run.snapshots.length === 0 ? (
          <p className="text-[12.5px] text-ink-soft">No database has been sent yet.</p>
        ) : (
          run.snapshots.map((snap, i) => <SnapshotCard key={`${snap.file}-${snap.user}-${i}`} snap={snap} />)
        )}
      </div>
    </div>
  );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-3 border-b border-divider py-1.5 last:border-0">
      <dt className="shrink-0 text-ink-faint">{label}</dt>
      <dd className="min-w-0 truncate text-right font-mono text-[12px] text-ink" title={String(children)}>
        {children}
      </dd>
    </div>
  );
}

function SnapshotCard({ snap }: { snap: RolloutSnapshot }) {
  if (!snap.ok) {
    return (
      <div className="rounded-[10px] bg-danger/8 p-3.5 text-[12.5px] ring-1 ring-danger/20">
        <p className="font-medium text-danger">
          {snap.file} · {snap.user}
        </p>
        <p className="mt-0.5 text-ink-soft">{snap.error}</p>
      </div>
    );
  }
  const replay = snap.replay;
  const good = replay?.state === "done" && !replay.rejected;
  const counts = snap.counts ?? {};
  return (
    <div className="rounded-[10px] bg-surface p-3.5 text-[12.5px] ring-1 ring-line">
      <div className="flex items-center justify-between gap-2">
        <p className="truncate font-semibold text-ink">{snap.schoolName || snap.file}</p>
        <span className="font-mono text-[11px] text-ink-faint">{snap.schoolCode}</span>
      </div>
      <p className="text-[11.5px] text-ink-faint">
        {snap.file} · {snap.user} · {snap.healthy ? "healthy" : "failed health check"}
      </p>
      <div className="mt-2.5 grid grid-cols-3 gap-2 text-center">
        <Mini label="Items" value={counts.items ?? 0} />
        <Mini label="Movements" value={counts.stock_movements ?? 0} />
        <Mini label="Unsynced" value={snap.unsynced ?? 0} />
      </div>
      {replay ? (
        <p className={`mt-2.5 ${good ? "text-success" : "text-warning"}`}>{replay.message}</p>
      ) : null}
      {replay?.reasons.length ? (
        <ul className="mt-1.5 space-y-0.5 font-mono text-[11px] text-ink-soft">
          {replay.reasons.slice(0, 5).map((r) => (
            <li key={r} className="truncate" title={r}>
              {r}
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}

function Mini({ label, value }: { label: string; value: number }) {
  return (
    <div className="rounded-[8px] bg-surface-alt px-2 py-1.5 ring-1 ring-line">
      <p className="font-mono text-[15px] font-bold text-ink">{value.toLocaleString()}</p>
      <p className="text-[10.5px] uppercase tracking-[0.08em] text-ink-faint">{label}</p>
    </div>
  );
}

const AGENT_STATUS: Record<string, { label: string; cls: string }> = {
  ok:      { label: "Running",  cls: "bg-success/12 text-success ring-success/25" },
  updated: { label: "Updated",  cls: "bg-primary/12 text-primary ring-primary/25" },
  error:   { label: "Error",    cls: "bg-danger/12  text-danger  ring-danger/25"  },
};

function AgentTable({ agents, now }: { agents: RolloutAgent[]; now: number }) {
  if (agents.length === 0) {
    return (
      <Empty>
        No update agents yet. Run the IT rollout command on a school computer to install one.
      </Empty>
    );
  }
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b border-line text-left text-[11px] uppercase tracking-[0.08em] text-ink-faint">
            <th className="pb-2 pr-4 font-medium">Computer</th>
            <th className="pb-2 pr-4 font-medium">Platform</th>
            <th className="pb-2 pr-4 font-medium">Version</th>
            <th className="pb-2 pr-4 font-medium">Last seen</th>
            <th className="pb-2 font-medium">Status</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {agents.map((a) => {
            const style = AGENT_STATUS[a.status] ?? { label: a.status, cls: "bg-surface-alt text-ink-soft ring-line" };
            const stale = now - new Date(a.ts).getTime() > 2 * 3600 * 1000;
            return (
              <tr key={a.machine_id} className={stale ? "opacity-50" : ""}>
                <td className="py-2.5 pr-4">
                  <div className="flex items-center gap-2">
                    <PlatformIcon platform={platformOf(a.platform)} size={16} />
                    <span className="font-medium text-ink">{a.hostname || a.machine_id.slice(0, 12)}</span>
                  </div>
                </td>
                <td className="py-2.5 pr-4 capitalize text-ink-soft">{a.platform || "—"}</td>
                <td className="py-2.5 pr-4 font-mono text-[12px] text-ink-soft">{a.version || "—"}</td>
                <td className="py-2.5 pr-4 text-ink-soft">{ago(a.ts, now)}</td>
                <td className="py-2.5">
                  <span
                    className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium ring-1 ${style.cls}`}
                    title={a.message}
                  >
                    {style.label}
                  </span>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
