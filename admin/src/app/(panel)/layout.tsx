import { redirect } from "next/navigation";
import type { ReactNode } from "react";

import { PanelShell, type NavGroup } from "@/components/side-nav";
import { SignOutButton } from "@/components/sign-out-button";
import { isProduction } from "@/lib/env";
import { currentAdminAccount } from "@/lib/admin-session";

const NAV: NavGroup[] = [
  {
    title: "Overview",
    items: [
      { href: "/overview", label: "Overview", hint: "Health, numbers and recent activity", icon: "overview" },
      { href: "/licences", label: "Licences", hint: "Manage school plans, seats, codes, and devices", icon: "licence" },
    ],
  },
  {
    title: "Billing",
    items: [
      { href: "/plans", label: "Plans & seats", hint: "Prices, months and computers per licence", icon: "plans" },
      { href: "/payments", label: "Payments", hint: "Mobile money and coupons", icon: "payments" },
    ],
  },
  {
    title: "Schools",
    items: [
      { href: "/schools", label: "School profiles", hint: "View school details stored by the backend", icon: "schools" },
      { href: "/accounts", label: "Accounts & access", hint: "Pause a school or deactivate a person", icon: "accounts" },
      { href: "/issues", label: "Issues", hint: "Review and resolve computer sign-in problems", icon: "overview" },
      { href: "/office", label: "Virtual office", hint: "See recent user sessions and live feedback", icon: "overview" },
      { href: "/devices", label: "Devices", hint: "Review computers registered with the backend", icon: "licence" },
    ],
  },
  {
    title: "Infrastructure",
    items: [
      { href: "/releases", label: "App releases", hint: "Publish updates to schools", icon: "releases" },
      { href: "/rollout", label: "IT rollout", hint: "One command to sync and update school computers", icon: "rollout" },
      { href: "/android-install", label: "Updating guide", hint: "Share a clean update guide for every device", icon: "android" },
      { href: "/content", label: "App content", hint: "Manage announcements and in-app feedback", icon: "content" },
      { href: "/feedback", label: "Feedback", hint: "Ask questions in the app and read responses", icon: "feedback" },
      { href: "/play", label: "Play Store", hint: "Publish the AAB and listing", icon: "play" },
      { href: "/backups", label: "Backups", hint: "Manage encrypted database backups", icon: "backups" },
    ],
  },
  {
    title: "Settings",
    items: [
      { href: "/settings", label: "Settings", hint: "Configure email delivery", icon: "overview" },
      { href: "/team", label: "Team access", hint: "Invite Admins and manage permissions", icon: "accounts" },
    ],
  },
];

const PERMISSION_BY_PAGE: Record<string, string> = {
  "/plans": "payments.manage",
  "/payments": "payments.manage",
  "/accounts": "accounts.manage",
  "/releases": "releases.manage",
  "/rollout": "fleet.manage",
  "/android-install": "fleet.manage",
  "/content": "content.manage",
  "/feedback": "content.manage",
  "/play": "play.manage",
  "/settings": "settings.manage",
  "/team": "team.manage",
  "/backups": "backups.manage",
  "/licences": "licences.manage",
  "/schools": "schools.manage",
  "/office": "devices.manage",
  "/devices": "devices.manage",
  "/issues": "issues.manage",
};

/**
 * What the layout knows after it has looked at the cookie and the server.
 *
 * Deciding once, here, is what keeps a broken deployment readable. Without it,
 * a dead session or an unreachable backend surfaces here, not as a bare 500 in
 * a child page.
 */
type Guard =
  | { kind: "signed-out" }
  | { kind: "expired" }
  | { kind: "blocked"; message: string }
  | { kind: "ready"; email: string; permissions: string[]; isOwner: boolean };

export default async function PanelLayout({ children }: { children: ReactNode }) {
  const guard = await inspectSession();

  // `redirect` is deliberately outside the try: it works by throwing, and a catch
  // would otherwise swallow it and render the wrong thing.
  if (guard.kind === "signed-out") redirect("/login");
  if (guard.kind === "expired") redirect("/login?reason=expired");
  if (guard.kind === "blocked") return <CannotStart message={guard.message} />;

  return (
    <PanelShell
      groups={NAV.map((group) => ({
        ...group,
        items: group.items.filter((item) => {
          const permission = PERMISSION_BY_PAGE[item.href];
          return (
            !permission ||
            guard.isOwner ||
            guard.permissions.includes("*") ||
            guard.permissions.includes(permission)
          );
        }),
      })).filter((group) => group.items.length > 0)}
      production={isProduction()}
      account={
        <div className="flex items-center gap-2.5 rounded-control px-1 py-1">
          <span className="grid size-8 shrink-0 place-items-center rounded-full bg-side-ink/10 text-[12px] font-semibold text-side-ink">
            {guard.email.slice(0, 1).toUpperCase()}
          </span>
          <div className="min-w-0 flex-1 leading-tight">
            <p className="truncate text-[12.5px] font-semibold text-side-ink">Kontaa workspace</p>
            <p className="truncate text-[11.5px] text-side-ink/50" title={guard.email}>
              {guard.email}
            </p>
          </div>
          <SignOutButton />
        </div>
      }
    >
      {children}
    </PanelShell>
  );
}

/**
 * Opens the sealed cookie and verifies the Admin session against Python/MySQL.
 */
async function inspectSession(): Promise<Guard> {
  try {
    const account = await currentAdminAccount();
    return {
      kind: "ready",
      email: account.email,
      permissions: account.permissions,
      isOwner: account.isOwner,
    };
  } catch (error) {
    if (error instanceof Error) {
      if ("status" in error && error.status === 401) return { kind: "expired" };
      return { kind: "blocked", message: error.message };
    }
    throw error;
  }
}

function CannotStart({ message }: { message: string }) {
  return (
    <main className="canvas-glow min-h-screen p-6 sm:p-10">
      <h1 className="text-[28px] font-bold leading-tight">Kontaa admin</h1>
      <p className="mt-2 max-w-prose text-[15px] text-ink-soft">
        The panel is running but cannot show any data yet. This is a server-side
        setting or a Python backend problem, not something to fix from a browser.
      </p>
      <p className="mt-4 max-w-prose rounded-[12px] bg-danger/10 px-4 py-3 text-[14px] text-danger ring-1 ring-danger/20">
        {message}
      </p>
      <p className="mt-4 text-[13px] text-ink-faint">
        <a className="underline" href="/overview">
          Try again
        </a>{" "}
        after changing the setting, or see admin/README.md for the required configuration.
      </p>
    </main>
  );
}
