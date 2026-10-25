import type { Metadata } from "next";
import type { ReactNode } from "react";

import "./globals.css";

export const metadata: Metadata = {
  title: {
    default: "Kontaa admin",
    template: "%s · Kontaa admin",
  },
  description:
    "Licences, school accounts and data backups for the Kontaa school stock system.",
  // The panel is never indexed and never frames anything.
  robots: { index: false, follow: false },
};

// Named props rather than Next's ambient `LayoutProps<"/">`: that alias only exists
// after a build has written .next/types and linked it through the gitignored
// next-env.d.ts, so `npm run typecheck` on a fresh clone would not resolve it.
export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en" className="h-full antialiased">
      <body className="min-h-full bg-canvas text-ink">{children}</body>
    </html>
  );
}
