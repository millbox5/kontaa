import type { Metadata } from "next";
import { notFound } from "next/navigation";

import { UpdatingGuide } from "@/components/rollout/updating-guide";
import { licenceServerUrl } from "@/lib/env";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Updating Kontaa",
  description: "Step-by-step guide to update Kontaa on Android, Windows and Linux.",
  robots: { index: false, follow: false },
};

/**
 * The public, shareable updating guide. The token is checked against the
 * licensing server so an administrator can switch the guide off or rotate the
 * URL, but the page itself only shows general update steps for each device.
 */
export default async function PublicUpdatingGuidePage({
  params,
  searchParams,
}: {
  params: Promise<{ token: string }>;
  searchParams: Promise<{ name?: string }>;
}) {
  const { token } = await params;
  const { name } = await searchParams;
  if (!/^[A-Za-z0-9_-]{32,64}$/.test(token)) notFound();

  const apiUrl = licenceServerUrl();
  if (!apiUrl) notFound();
  const response = await fetch(
    `${apiUrl}/api/v1/app/android-rollout/${encodeURIComponent(token)}`,
    { cache: "no-store" },
  );
  if (response.status === 404) notFound();
  if (!response.ok) {
    throw new Error(`The rollout service replied ${response.status}.`);
  }

  return <UpdatingGuide token={token} name={cleanName(name)} />;
}

/** The admin can greet the person they send the link to; keep it short and plain. */
function cleanName(value?: string): string {
  if (typeof value !== "string") return "";
  return value.replace(/\s+/g, " ").trim().slice(0, 60);
}
