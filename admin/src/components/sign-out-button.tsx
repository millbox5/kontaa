"use client";

import { useRouter } from "next/navigation";

import { Icon } from "./icons";

/** Clears the sealed session and returns to the sign-in page. */
export function SignOutButton() {
  const router = useRouter();

  async function signOut() {
    await fetch("/api/auth/logout", { method: "POST", cache: "no-store" }).catch(() => {});
    router.replace("/login");
    router.refresh();
  }

  return (
    <button
      type="button"
      onClick={signOut}
      title="Sign out"
      aria-label="Sign out"
      className="grid size-8 shrink-0 place-items-center rounded-[8px] text-side-ink/50 transition-colors hover:bg-danger/15 hover:text-danger"
    >
      <Icon name="logout" />
    </button>
  );
}
