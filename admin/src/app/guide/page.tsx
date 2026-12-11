import type { Metadata } from "next";
import { GuideContent } from "./_content";

export const metadata: Metadata = {
  title: "Update Guide – Kontaa",
  description: "How to update the Kontaa app on Android, Windows, and Linux.",
};

export default function UpdateGuidePage() {
  return <GuideContent />;
}
