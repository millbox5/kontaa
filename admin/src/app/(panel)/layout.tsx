import { cookies } from "next/headers";
import Link from "next/link";
import { redirect } from "next/navigation";
import type { ReactNode } from "react";

import { SideNav, type NavItem } from "@/components/side-nav";
import { SignOutButton } from "@/components/sign-out-button";
import { PanelConfigError } from "@/lib/env";
import {
  StaleAdminToken,
  assertAdminTokenLive,
  clientForToken,
  pocketbaseMessage,
} from "@/lib/pocketbase";
import { ensureCollections } from "@/lib/registry";
import { SESSION_COOKIE, openSession } from "@/lib/session";

const NAV: NavItem[] = [
  { href: "/licences", label: "Licences", hint: "Issue and revoke keys" },
  { href: "/payments", label: "Payments", hint: "Mobile money and coupons" },
  { href: "/releases", label: "App releases", hint: "Publish updates to schools" },
  { href: "/schools", label: "Schools", hint: "Tenants and their details" },
  { href: "/accounts", label: "Accounts", hint: "Disable or delete users" },
  { href: "/devices", label: "Devices", hint: "What has been syncing" },
  { href: "/backups", label: "Backups", hint: "Whole instance and per school" },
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
    <div className="flex min-h-screen">
      <aside className="flex w-64 shrink-0 flex-col border-r border-line bg-surface">
        <Link href="/licences" className="flex items-center gap-3 border-b border-line px-4 py-4">
          <span className="inline-block size-8 bg-brand-green" aria-hidden />
          <span>
            <span className="block text-[15px] font-bold leading-tight">Kontaa</span>
            <span className="block text-[13px] text-ink-soft">Administration</span>
          </span>
        </Link>

        <SideNav items={NAV} />

        <div className="border-t border-line p-4">
          <p className="truncate text-[13px] text-ink-soft" title={guard.email}>
            {guard.email}
          </p>
          <SignOutButton />
        </div>
      </aside>

      <main className="min-w-0 flex-1 p-6">{children}</main>
    </div>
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
    <main className="p-6">
      <h1 className="text-[32px] font-bold leading-tight">Kontaa admin</h1>
      <p className="mt-2 max-w-prose text-[15px] text-ink-soft">
        The panel is running but cannot show any data yet. This is a server-side
        setting or a PocketBase problem, not something to fix from a browser.
      </p>
      <p className="mt-4 max-w-prose border border-danger bg-danger/5 px-3 py-2 text-[15px] text-danger">
        {message}
      </p>
      <p className="mt-4 text-[13px] text-ink-faint">
        <a className="underline" href="/licences">
          Try again
        </a>{" "}
        after changing the setting, or see admin/README.md for what each variable is for.
      </p>
    </main>
  );
}
