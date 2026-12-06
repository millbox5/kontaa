"use client";

import {
  Banknote,
  CircleCheck,
  CircleArrowUp,
  Hourglass,
  LoaderCircle,
  MonitorX,
  Plus,
  Power,
  RotateCcw,
  SearchX,
  Unplug,
  Users,
  UserX,
  WifiOff,
  X,
  Zap,
  type LucideIcon,
} from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";

import { PlatformIcon } from "@/components/platform-icon";
import { Pill } from "@/components/ui";
import {
  categoryOf,
  timeAgo,
  type FixId,
  type IssueCategory,
  type IssueKind,
  type PanelIssue,
  type Severity,
} from "@/lib/issues-model";

import { useIssueFix } from "./use-issue-fix";

const KIND_ICON: Record<IssueKind, LucideIcon> = {
  inactive: Power,
  seat_limit: Users,
  device_revoked: MonitorX,
  no_school: UserX,
  school_missing: SearchX,
  paid_not_active: Banknote,
  payment_stuck: Hourglass,
  silent_computer: WifiOff,
  old_version: CircleArrowUp,
};

const SEVERITY_STYLE: Record<Severity, { bar: string; tile: string }> = {
  high: { bar: "bg-danger", tile: "bg-danger/12 text-danger" },
  medium: { bar: "bg-warning", tile: "bg-warning/12 text-warning" },
  low: { bar: "bg-ink-faint/50", tile: "bg-surface-alt text-ink-soft" },
};

const FILTERS: { id: IssueCategory | "all"; label: string }[] = [
  { id: "all", label: "Everything" },
  { id: "activation", label: "Activation" },
  { id: "seats", label: "Seats" },
  { id: "payments", label: "Payments" },
  { id: "computers", label: "Computers" },
];

const MAX_CHIPS = 4;
const REFRESH_MS = 30_000;

function fixLabel(fix: FixId, issue: PanelIssue): string {
  switch (fix) {
    case "activate":
      return "Activate now";
    case "addSeat":
      return "Add a seat";
    case "restoreDevices":
      return issue.deviceIds.length === 1 ? "Restore computer" : `Restore ${issue.deviceIds.length} computers`;
    case "freeSeats":
      return `Free ${issue.deviceIds.length} unused ${issue.deviceIds.length === 1 ? "seat" : "seats"}`;
    case "dismiss":
      return "Dismiss";
    case "reopen":
      return "Reopen";
  }
}

const FIX_ICON: Record<FixId, LucideIcon> = {
  activate: Zap,
  addSeat: Plus,
  restoreDevices: RotateCcw,
  freeSeats: Unplug,
  dismiss: X,
  reopen: RotateCcw,
};

function IssueCard({
  issue,
  now,
  onDone,
}: {
  issue: PanelIssue;
  now: number;
  onDone: (message: string) => void;
}) {
  const fix = useIssueFix(onDone);
  const style = SEVERITY_STYLE[issue.severity];
  const Icon = KIND_ICON[issue.kind];
  const [primary, ...others] = issue.fixes.filter((id) => id !== "dismiss");
  const canDismiss = issue.fixes.includes("dismiss");

  function perform(id: FixId) {
    if (
      id === "freeSeats" &&
      !window.confirm(
        `Free ${issue.deviceIds.length} seat${issue.deviceIds.length === 1 ? "" : "s"} at ${issue.schoolName || issue.schoolCode}? A computer still in use takes one back at its next check-in.`,
      )
    ) {
      return;
    }
    void fix.run({
      fix: id,
      schoolId: issue.schoolId,
      deviceIds: issue.deviceIds,
      recordedIds: issue.recordedIds,
    });
  }

  function button(id: FixId, tone: "primary" | "default" | "quiet") {
    const Glyph = FIX_ICON[id];
    const running = fix.busy === id;
    const base =
      "inline-flex min-h-[38px] items-center justify-center gap-2 rounded-[10px] px-3.5 text-[13.5px] font-semibold transition-colors disabled:pointer-events-none disabled:opacity-50";
    const tones = {
      primary: "bg-brand text-white hover:bg-brand-hover",
      default: "bg-surface-alt text-ink ring-1 ring-line hover:bg-surface-raised",
      quiet: "text-ink-faint hover:bg-surface-alt hover:text-ink",
    };
    return (
      <button
        key={id}
        type="button"
        disabled={fix.busy !== null}
        onClick={() => perform(id)}
        className={`${base} ${tones[tone]}`}
      >
        {running ? <LoaderCircle size={15} className="animate-spin" /> : <Glyph size={15} />}
        {fixLabel(id, issue)}
      </button>
    );
  }

  const shown = issue.devices.slice(0, MAX_CHIPS);
  const hidden = issue.devices.length - shown.length;

  return (
    <article className="relative overflow-hidden rounded-[14px] bg-surface ring-1 ring-card-bd">
      <span className={`absolute inset-y-0 left-0 w-1 ${style.bar}`} aria-hidden />
      <div className="flex flex-col gap-4 p-5 pl-6 lg:flex-row lg:items-start lg:gap-6">
        <div className="flex min-w-0 flex-1 gap-4">
          <span className={`grid size-10 shrink-0 place-items-center rounded-xl ${style.tile}`}>
            <Icon size={19} strokeWidth={2} />
          </span>
          <div className="min-w-0 flex-1">
            <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1">
              <h3 className="text-[15px] font-semibold leading-snug text-ink">{issue.title}</h3>
              <Pill tone="neutral">{issue.source === "reported" ? "Reported by the app" : "Detected"}</Pill>
            </div>
            <p className="mt-0.5 text-[13px] text-ink-soft">
              <span className="font-semibold text-ink">{issue.schoolName || "Unknown school"}</span>
              {issue.schoolCode ? (
                <span className="ml-2 font-mono text-[12px] text-ink-faint">{issue.schoolCode}</span>
              ) : null}
            </p>
            <p className="mt-2 max-w-2xl text-[13px] leading-relaxed text-ink-soft">{issue.detail}</p>

            {shown.length > 0 ? (
              <ul className="mt-3 flex flex-wrap gap-2">
                {shown.map((device) => (
                  <li
                    key={`${device.installId}-${device.label}`}
                    className="inline-flex max-w-full items-center gap-2 rounded-lg bg-surface-alt py-1 pl-1 pr-2.5 text-[12px] ring-1 ring-line"
                  >
                    <PlatformIcon platform={device.platform} size={12} small />
                    <span className="truncate font-semibold text-ink">{device.label}</span>
                    {device.appVersion ? <span className="text-ink-faint">{device.appVersion}</span> : null}
                    {device.attempts > 1 ? <span className="text-ink-faint">×{device.attempts}</span> : null}
                  </li>
                ))}
                {hidden > 0 ? (
                  <li className="inline-flex items-center px-1 text-[12px] text-ink-faint">+{hidden} more</li>
                ) : null}
              </ul>
            ) : null}

            <p className="mt-3 text-[12px] text-ink-faint">
              {issue.attempts > 0 ? `${issue.attempts} attempt${issue.attempts === 1 ? "" : "s"} · ` : ""}
              {issue.firstSeen && issue.source === "reported"
                ? `first ${timeAgo(issue.firstSeen, now)} · `
                : ""}
              {issue.source === "reported" ? "last " : "since "}
              {timeAgo(issue.lastSeen, now)}
            </p>
          </div>
        </div>

        <div className="flex shrink-0 flex-wrap items-center gap-2 lg:w-[210px] lg:flex-col lg:items-stretch">
          {primary ? button(primary, "primary") : null}
          {others.map((id) => button(id, "default"))}
          {issue.link ? (
            <Link
              href={issue.link.href}
              className="inline-flex min-h-[38px] items-center justify-center rounded-[10px] bg-surface-alt px-3.5 text-[13.5px] font-semibold text-ink ring-1 ring-line hover:bg-surface-raised"
            >
              {issue.link.label}
            </Link>
          ) : null}
          {canDismiss ? button("dismiss", "quiet") : null}
        </div>
      </div>
      {fix.error ? (
        <p className="border-t border-divider bg-danger/10 px-6 py-2.5 text-[13px] text-danger" role="alert">
          {fix.error}
        </p>
      ) : null}
    </article>
  );
}

/** The filterable list of problems, kept fresh while the tab is open. */
export function IssueBoard({ issues, generatedAt }: { issues: PanelIssue[]; generatedAt: number }) {
  const router = useRouter();
  const [filter, setFilter] = useState<IssueCategory | "all">("all");
  const [now, setNow] = useState(generatedAt);
  const [toast, setToast] = useState<{ id: number; text: string } | null>(null);

  useEffect(() => {
    const timer = window.setInterval(() => {
      setNow(Date.now());
      if (document.visibilityState === "visible") router.refresh();
    }, REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [router]);

  useEffect(() => {
    if (!toast) return;
    const timer = window.setTimeout(() => setToast(null), 7000);
    return () => window.clearTimeout(timer);
  }, [toast]);

  const counts = new Map<IssueCategory | "all", number>([["all", issues.length]]);
  for (const issue of issues) {
    const category = categoryOf(issue.kind);
    counts.set(category, (counts.get(category) ?? 0) + 1);
  }

  const visible = issues.filter((issue) => filter === "all" || categoryOf(issue.kind) === filter);
  const urgent = visible.filter((issue) => issue.severity !== "low");
  const watching = visible.filter((issue) => issue.severity === "low");

  const announce = (text: string) => setToast({ id: Date.now(), text });

  return (
    <div className="space-y-6">
      <nav className="flex flex-wrap gap-2" aria-label="Filter issues">
        {FILTERS.map((item) => {
          const total = counts.get(item.id) ?? 0;
          const on = filter === item.id;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => setFilter(item.id)}
              aria-pressed={on}
              className={`rounded-full px-3.5 py-1.5 text-[13px] font-semibold ring-1 transition-colors ${
                on
                  ? "bg-primary/15 text-primary ring-primary/30"
                  : "text-ink-soft ring-line hover:bg-surface-alt"
              }`}
            >
              {item.label}
              <span className={`ml-1.5 tabular-nums ${on ? "text-primary" : "text-ink-faint"}`}>{total}</span>
            </button>
          );
        })}
      </nav>

      {visible.length === 0 ? (
        <div className="rounded-[14px] border border-dashed border-line px-6 py-14 text-center">
          <span className="mx-auto grid size-12 place-items-center rounded-full bg-success/12 text-success">
            <CircleCheck size={24} />
          </span>
          <h3 className="mt-4 text-[16px] font-semibold text-ink">
            {issues.length === 0 ? "All clear" : "Nothing in this group"}
          </h3>
          <p className="mx-auto mt-1 max-w-md text-[13px] text-ink-soft">
            {issues.length === 0
              ? "No school is stuck right now. When a computer is refused at sign-in, or a payment arrives without switching a school on, it shows up here by itself."
              : "Pick another filter to see the rest."}
          </p>
        </div>
      ) : null}

      {urgent.length > 0 ? (
        <section className="space-y-3" aria-label="Needs a fix">
          <h2 className="text-[12px] font-semibold uppercase tracking-[0.1em] text-ink-faint">
            Needs a fix · {urgent.length}
          </h2>
          {urgent.map((issue) => (
            <IssueCard key={issue.id} issue={issue} now={now} onDone={announce} />
          ))}
        </section>
      ) : null}

      {watching.length > 0 ? (
        <section className="space-y-3" aria-label="Worth watching">
          <h2 className="text-[12px] font-semibold uppercase tracking-[0.1em] text-ink-faint">
            Worth watching · {watching.length}
          </h2>
          {watching.map((issue) => (
            <IssueCard key={issue.id} issue={issue} now={now} onDone={announce} />
          ))}
        </section>
      ) : null}

      {toast ? (
        <div
          key={toast.id}
          role="status"
          className="fixed bottom-5 right-5 z-50 flex max-w-sm items-start gap-3 rounded-xl bg-toast px-4 py-3 text-[13.5px] font-semibold text-toast-ink shadow-pop ring-1 ring-success/30"
        >
          <CircleCheck size={18} className="mt-px shrink-0" />
          <span>{toast.text}</span>
        </div>
      ) : null}
    </div>
  );
}
