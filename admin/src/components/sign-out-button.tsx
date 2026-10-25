"use client";

import { useRouter } from "next/navigation";

import { Button } from "./ui";

/** Clears the sealed session and returns to the sign-in page. */
export function SignOutButton() {
  const router = useRouter();

  async function signOut() {
    await fetch("/api/auth/logout", { method: "POST", cache: "no-store" }).catch(() => {});
    router.replace("/login");
    router.refresh();
  }

  return (
    <Button type="button" tone="quiet" className="mt-2 w-full justify-start px-0" onClick={signOut}>
      Sign out
    </Button>
  );
}
