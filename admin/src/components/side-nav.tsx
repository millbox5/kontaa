"use client";

import {
  CreditCard,
  DatabaseBackup,
  KeyRound,
  Layers,
  LayoutGrid,
  LifeBuoy,
  Megaphone,
  MessageSquareHeart,
  Menu,
  MonitorSmartphone,
  PanelsTopLeft,
  Rocket,
  School,
  Sparkles,
  Store,
  Smartphone,
  Table2,
  Terminal,
  Trash2,
  Users,
  X,
  type LucideIcon,
} from "lucide-react";
import Image from "next/image";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState, type ReactNode } from "react";

import { useIssueCount } from "./issues/use-issue-count";
import { AdminBackground } from "./admin-background";
import { applyMode, readMode } from "./theme";
import { ThemeToggle } from "./theme-toggle";

export type NavIcon =
  | "overview"
  | "issues"
  | "licence"
  | "plans"
  | "payments"
  | "releases"
  | "rollout"
  | "android"
  | "content"
  | "feedback"
  | "play"
  | "schools"
  | "accounts"
  | "devices"
  | "office"
  | "records"
  | "backups"
  | "danger";

const ICONS: Record<NavIcon, LucideIcon> = {
  overview: LayoutGrid,
  issues: LifeBuoy,
  licence: KeyRound,
  plans: Layers,
  payments: CreditCard,
  releases: Rocket,
  rollout: Terminal,
  android: Smartphone,
  content: Megaphone,
  feedback: MessageSquareHeart,
  play: Store,
  schools: School,
  accounts: Users,
  devices: MonitorSmartphone,
  office: PanelsTopLeft,
  records: Table2,
  backups: DatabaseBackup,
  danger: Trash2,
};

export interface NavItem {
  href: string;
  label: string;
  hint: string;
  icon: NavIcon;
  /** Show the live count of problems blocking a school. */
  live?: "issues";
}

export interface NavGroup {
  title: string;
  items: NavItem[];
}

function isActive(pathname: string, href: string) {
  return pathname === href || pathname.startsWith(`${href}/`);
}

function Sidebar({
  groups,
  account,
  onNavigate,
}: {
  groups: NavGroup[];
  account: ReactNode;
  onNavigate?: () => void;
}) {
  const pathname = usePathname();
  const issues = useIssueCount();

  return (
    <div className="flex h-full w-full flex-col bg-side text-side-ink">
      <Link
        href="/overview"
        onClick={onNavigate}
        aria-label="Kontaa admin home"
        className="flex h-16 shrink-0 items-center gap-2.5 px-5"
      >
        <Image src="/logo.png" alt="" width={21} height={24} className="h-6 w-auto" aria-hidden />
        <span className="font-display text-[17px] font-semibold tracking-tight">Kontaa</span>
        <span className="rounded-full bg-side-ink/[0.12] px-2 py-px text-[10px] font-semibold uppercase tracking-wide text-side-ink/60">
          admin
        </span>
      </Link>

      <nav className="min-h-0 flex-1 space-y-5 overflow-y-auto px-3 py-3" aria-label="Main">
        {groups.map((group) => (
          <div key={group.title}>
            <p className="px-3 pb-1.5 text-[11px] font-semibold uppercase tracking-[0.08em] text-side-ink/45">
              {group.title}
            </p>
            <ul className="space-y-0.5">
              {group.items.map((item) => {
                const Icon = ICONS[item.icon];
                const active = isActive(pathname, item.href);
                const count = item.live === "issues" ? issues : 0;
                return (
                  <li key={item.href}>
                    <Link
                      href={item.href}
                      onClick={onNavigate}
                      title={item.hint}
                      aria-current={active ? "page" : undefined}
                      className={`group flex h-9 items-center gap-3 rounded-lg px-3 text-[13.5px] font-medium transition-colors ${
                        active
                          ? "bg-side-ink/10 text-side-ink"
                          : "text-side-ink/70 hover:bg-side-ink/5 hover:text-side-ink"
                      }`}
                    >
                      <Icon
                        size={18}
                        strokeWidth={2}
                        className={
                          active
                            ? "text-side-accent"
                            : "text-side-ink/55 group-hover:text-side-ink/85"
                        }
                      />
                      <span className="flex-1 truncate">{item.label}</span>
                      {count > 0 ? (
                        <span className="rounded-full bg-brand px-1.5 py-px text-[11px] font-semibold tabular-nums text-white">
                          {count > 99 ? "99+" : count}
                        </span>
                      ) : null}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        ))}
      </nav>

      <div className="space-y-3 border-t border-side-ink/10 p-3">
        <Link
          href="/schools#waiting"
          onClick={onNavigate}
          className="relative block overflow-hidden rounded-xl bg-brand px-3.5 py-3 text-white transition-colors hover:bg-brand-hover"
        >
          <span className="absolute -bottom-10 -right-8 h-16 w-16 rounded-full bg-[#9fcb00]" aria-hidden />
          <span className="absolute -bottom-11 -right-6 h-16 w-16 rounded-full bg-white" aria-hidden />
          <span className="relative flex items-center gap-1.5 text-[13px] font-semibold">
            <Sparkles size={14} strokeWidth={2.25} />
            Activate a school
          </span>
          <span className="relative block text-xs text-white/70">One click. No keys to send.</span>
        </Link>
        {account}
      </div>
    </div>
  );
}

/**
 * The panel frame: a fixed shadow-grey sidebar (a slide-over on narrow
 * screens), a top bar with the section and the theme switch, and a content area
 * that scrolls on its own so the page itself never does.
 */
export function PanelShell({
  groups,
  account,
  production,
  children,
}: {
  groups: NavGroup[];
  account: ReactNode;
  production: boolean;
  children: ReactNode;
}) {
  const pathname = usePathname();
  const [openOn, setOpenOn] = useState<string | null>(null);
  const open = openOn === pathname;
  const current = groups.flatMap((g) => g.items).find((item) => isActive(pathname, item.href));

  // "System" follows the operating system as it changes.
  useEffect(() => {
    const media = window.matchMedia("(prefers-color-scheme: light)");
    const onChange = () => {
      if (readMode() === "system") applyMode("system");
    };
    media.addEventListener("change", onChange);
    return () => media.removeEventListener("change", onChange);
  }, []);

  return (
    <div className="flex h-screen overflow-hidden bg-canvas">
      <aside className="hidden w-60 shrink-0 border-r border-side-ink/10 lg:block">
        <Sidebar groups={groups} account={account} />
      </aside>

      {open ? (
        <div className="fixed inset-0 z-40 lg:hidden">
          <button
            type="button"
            aria-label="Close menu"
            className="absolute inset-0 bg-black/60"
            onClick={() => setOpenOn(null)}
          />
          <aside className="absolute inset-y-0 left-0 w-[270px] shadow-pop">
            <button
              type="button"
              aria-label="Close menu"
              className="absolute right-3 top-4 z-10 grid size-8 place-items-center rounded-lg text-side-ink/70 hover:bg-side-ink/10"
              onClick={() => setOpenOn(null)}
            >
              <X size={16} />
            </button>
            <Sidebar groups={groups} account={account} onNavigate={() => setOpenOn(null)} />
          </aside>
        </div>
      ) : null}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="flex h-16 shrink-0 items-center gap-3 border-b border-line bg-surface/90 px-4 backdrop-blur sm:px-8">
          <button
            type="button"
            aria-label="Open menu"
            className="grid size-9 place-items-center rounded-lg text-ink-soft hover:bg-surface-raised lg:hidden"
            onClick={() => setOpenOn(pathname)}
          >
            <Menu size={18} />
          </button>
          <div className="flex min-w-0 items-center gap-1.5 text-[13px]">
            <span className="text-ink-faint">Kontaa</span>
            <span className="text-ink-faint">/</span>
            <span className="truncate font-semibold text-ink">{current?.label ?? "Panel"}</span>
          </div>
          <div className="ml-auto flex items-center gap-2.5">
            <span
              className={`hidden items-center gap-2 rounded-full border px-3 py-1 text-[12px] font-semibold sm:inline-flex ${
                production
                  ? "border-line bg-surface text-ink-soft"
                  : "border-warning/30 bg-warning/10 text-warning"
              }`}
            >
              <span
                className={`size-1.5 rounded-full ${production ? "bg-success" : "bg-warning"}`}
                aria-hidden
              />
              {production ? "Production" : "Development"}
            </span>
            <ThemeToggle />
          </div>
        </header>

        <main className="relative min-h-0 flex-1 overflow-hidden">
          <AdminBackground />
          <div className="relative z-10 h-full overflow-y-auto">
            <div className="mx-auto w-full max-w-[1280px] px-4 py-6 sm:px-8 lg:py-8">{children}</div>
          </div>
        </main>
      </div>
    </div>
  );
}
