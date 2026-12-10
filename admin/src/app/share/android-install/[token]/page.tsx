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
}: {
  params: Promise<{ token: string }>;
}) {
  const { token } = await params;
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

  return <UpdatingGuide />;
}
