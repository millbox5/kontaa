import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import type { ReactNode } from "react";

import { PanelShell, type NavGroup } from "@/components/side-nav";
import { SignOutButton } from "@/components/sign-out-button";
import { PanelConfigError, isProduction } from "@/lib/env";
import {
  StaleAdminToken,
  assertAdminTokenLive,
  clientForToken,
  pocketbaseMessage,
} from "@/lib/pocketbase";
import { ensureCollections } from "@/lib/registry";
import { SESSION_COOKIE, openSession } from "@/lib/session";

const NAV: NavGroup[] = [
  {
    title: "Overview",
    items: [
      { href: "/overview", label: "Overview", hint: "Health, numbers and recent activity", icon: "overview" },
      { href: "/issues", label: "Issues", hint: "What schools are stuck on, with one-click fixes", icon: "issues", live: "issues" },
      { href: "/licences", label: "Legacy licences", hint: "Old keys and codes for 1.6.x installs", icon: "licence" },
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
      { href: "/schools", label: "Schools", hint: "Tenants and their details", icon: "schools" },
      { href: "/office", label: "Virtual office", hint: "See users and computers online", icon: "office" },
      { href: "/accounts", label: "Accounts & access", hint: "Pause a school or deactivate a person; the app obeys", icon: "accounts" },
      { href: "/records", label: "Records", hint: "Remove, restore, or purge any row", icon: "records" },
      { href: "/devices", label: "Devices", hint: "What has been syncing", icon: "devices" },
    ],
  },
  {
    title: "Infrastructure",
    items: [
      { href: "/releases", label: "App releases", hint: "Publish updates to schools", icon: "releases" },
      { href: "/rollout", label: "IT rollout", hint: "One command to sync and update school computers", icon: "rollout" },
      { href: "/android-install", label: "Android rollout", hint: "Share a controlled USB install guide with school IT", icon: "android" },
      { href: "/content", label: "App content", hint: "Dashboard illustration and announcements in any language", icon: "content" },
      { href: "/feedback", label: "Feedback", hint: "Pop up a question in the app and read the answers", icon: "feedback" },
      { href: "/play", label: "Play Store", hint: "Publish the AAB, listing and screenshots", icon: "play" },
      { href: "/backups", label: "Backups", hint: "Whole instance and per school", icon: "backups" },
    ],
  },
  {
    title: "Settings",
    items: [
      { href: "/settings", label: "Settings", hint: "Email (SMTP) and server credentials", icon: "overview" },
      { href: "/danger", label: "Danger zone", hint: "Erase all test data", icon: "danger" },
    ],
  },
];

/**
 * What the layout knows after it has looked at the cookie and the server.
 *
 * Deciding once, here, is what keeps a broken deployment readable. Without it a
 * dead token or an unreachable PocketBase surfaces three levels down — inside a
 * `getList` in a page — and comes back as a bare 500 with the real reason only in
 * the container log.
 */
type Guard =
  | { kind: "signed-out" }
  | { kind: "expired" }
  | { kind: "blocked"; message: string }
  | { kind: "ready"; email: string };

export default async function PanelLayout({ children }: { children: ReactNode }) {
  const guard = await inspectSession();

  // `redirect` is deliberately outside the try: it works by throwing, and a catch
  // would otherwise swallow it and render the wrong thing.
  if (guard.kind === "signed-out") redirect("/login");
  if (guard.kind === "expired") redirect("/login?reason=expired");
  if (guard.kind === "blocked") return <CannotStart message={guard.message} />;

  return (
    <PanelShell
      groups={NAV}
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
 * Opens the sealed cookie, proves the token inside it still works, and makes sure
 * the panel's own collections exist.
 */
async function inspectSession(): Promise<Guard> {
  try {
    const store = await cookies();
    const session = openSession(store.get(SESSION_COOKIE)?.value);
    if (!session) return { kind: "signed-out" };

    const pb = clientForToken(session.token);
    await assertAdminTokenLive(pb);
    await ensureCollections(pb);
    return { kind: "ready", email: session.email };
  } catch (error) {
    if (error instanceof StaleAdminToken) return { kind: "expired" };
    if (error instanceof PanelConfigError) return { kind: "blocked", message: error.message };
    if (error instanceof Error) {
      return { kind: "blocked", message: pocketbaseMessage(error, error.message) };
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
        setting or a PocketBase problem, not something to fix from a browser.
      </p>
      <p className="mt-4 max-w-prose rounded-[12px] bg-danger/10 px-4 py-3 text-[14px] text-danger ring-1 ring-danger/20">
        {message}
      </p>
      <p className="mt-4 text-[13px] text-ink-faint">
        <a className="underline" href="/overview">
          Try again
        </a>{" "}
        after changing the setting, or see admin/README.md for what each variable is for.
      </p>
    </main>
  );
}
