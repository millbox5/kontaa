"use client";

import {
  CreditCard,
  DatabaseBackup,
  KeyRound,
  Layers,
  LayoutGrid,
  Menu,
  MonitorSmartphone,
  Palette,
  Plus,
  Rocket,
  School,
  Store,
  Table2,
  Trash2,
  Users,
  X,
  type LucideIcon,
} from "lucide-react";
import Image from "next/image";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState, type ReactNode } from "react";

import { applyMode, readMode } from "./theme";
import { ThemeToggle } from "./theme-toggle";

export type NavIcon =
  | "overview"
  | "licence"
  | "plans"
  | "payments"
  | "releases"
  | "play"
  | "schools"
  | "accounts"
  | "devices"
  | "records"
  | "backups"
  | "tokens"
  | "danger";

const ICONS: Record<NavIcon, LucideIcon> = {
  overview: LayoutGrid,
  licence: KeyRound,
  plans: Layers,
  payments: CreditCard,
  releases: Rocket,
  play: Store,
  schools: School,
  accounts: Users,
  devices: MonitorSmartphone,
  records: Table2,
  backups: DatabaseBackup,
  tokens: Palette,
  danger: Trash2,
};

export interface NavItem {
  href: string;
  label: string;
  hint: string;
  icon: NavIcon;
  badge?: number;
}

export interface NavGroup {
  title: string;
  items: NavItem[];
}

function isActive(pathname: string, href: string) {
  return pathname === href || pathname.startsWith(`${href}/`);
}

/** Pages that lay out their own columns and scrolling. */
const FULL_BLEED = ["/appearance"];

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
  return (
    <div className="flex h-full flex-col">
      <Link
        href="/overview"
        onClick={onNavigate}
        className="mx-3 mt-3 flex items-center gap-2.5 rounded-control px-2 py-2 hover:bg-surface-raised"
      >
        <Image
          src="/logo.png"
          alt=""
          width={21}
          height={24}
          className="h-6 w-auto"
          aria-hidden
        />
        <span className="text-[13px] font-semibold text-ink">Kontaa</span>
        <span className="ml-auto rounded-full bg-pill px-1.5 text-[11px] font-medium text-ink-soft">
          admin
        </span>
      </Link>

      <nav className="mt-2 min-h-0 flex-1 space-y-4 overflow-y-auto px-3 pb-3">
        {groups.map((group) => (
          <div key={group.title}>
            <p className="px-2 pb-1 text-[10.5px] font-medium uppercase tracking-[0.08em] text-ink-faint">
              {group.title}
            </p>
            <div className="space-y-px">
              {group.items.map((item) => {
                const Icon = ICONS[item.icon];
                const active = isActive(pathname, item.href);
                return (
                  <Link
                    key={item.href}
                    href={item.href}
                    onClick={onNavigate}
                    title={item.hint}
                    aria-current={active ? "page" : undefined}
                    className={`flex items-center gap-2.5 rounded-control px-2 py-1.5 text-[13px] transition-colors ${
                      active
                        ? "bg-pill font-medium text-ink"
                        : "text-ink-soft hover:bg-surface-raised hover:text-ink"
                    }`}
                  >
                    <Icon size={15} strokeWidth={1.75} className={active ? "text-ink" : "text-ink-faint"} />
                    <span className="truncate">{item.label}</span>
                    {item.badge ? (
                      <span className="ml-auto grid min-w-[18px] place-items-center rounded-full bg-warning/15 px-1 text-[10.5px] font-semibold text-warning">
                        {item.badge}
                      </span>
                    ) : null}
                  </Link>
                );
              })}
            </div>
          </div>
        ))}
      </nav>

      <div className="space-y-2 border-t border-divider p-3">
        <Link
          href="/schools"
          onClick={onNavigate}
          className="flex w-full items-center justify-center gap-1.5 rounded-control bg-primary px-3 py-2 text-[13px] font-semibold text-on-primary transition-colors hover:bg-primary-dark"
        >
          <Plus size={15} strokeWidth={2.25} />
          Activate a school
        </Link>
        {account}
      </div>
    </div>
  );
}

/**
 * The panel frame: a fixed left sidebar (a slide-over on narrow screens), a
 * top bar with the section and the theme switch, and a content area that
 * scrolls on its own so the page itself never does.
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
  const fullBleed = FULL_BLEED.some((path) => isActive(pathname, path));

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
      <aside className="hidden w-[250px] shrink-0 border-r border-divider lg:block">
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
          <aside className="absolute inset-y-0 left-0 w-[270px] border-r border-divider bg-canvas shadow-pop">
            <button
              type="button"
              aria-label="Close menu"
              className="absolute right-3 top-3.5 z-10 grid size-7 place-items-center rounded-control text-ink-soft hover:bg-surface-raised"
              onClick={() => setOpenOn(null)}
            >
              <X size={15} />
            </button>
            <Sidebar groups={groups} account={account} onNavigate={() => setOpenOn(null)} />
          </aside>
        </div>
      ) : null}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="flex h-12 shrink-0 items-center gap-3 border-b border-divider px-4 sm:px-5">
          <button
            type="button"
            aria-label="Open menu"
            className="grid size-8 place-items-center rounded-control text-ink-soft hover:bg-surface-raised lg:hidden"
            onClick={() => setOpenOn(pathname)}
          >
            <Menu size={16} />
          </button>
          <div className="flex min-w-0 items-center gap-1.5 text-[13px]">
            <span className="text-ink-faint">Kontaa</span>
            <span className="text-ink-faint">/</span>
            <span className="truncate font-medium text-ink">{current?.label ?? "Panel"}</span>
          </div>
          <div className="ml-auto flex items-center gap-2">
            <span
              className={`hidden items-center gap-1.5 rounded-full px-2 py-0.5 text-[11.5px] font-medium sm:inline-flex ${
                production ? "bg-success/12 text-success" : "bg-warning/12 text-warning"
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

        <main className="min-h-0 flex-1 overflow-hidden">
          {fullBleed ? (
            children
          ) : (
            <div className="h-full overflow-y-auto">
              <div className="mx-auto w-full max-w-[1280px] px-4 py-6 sm:px-6 lg:px-8">
                {children}
              </div>
            </div>
          )}
        </main>
      </div>
    </div>
  );
}
