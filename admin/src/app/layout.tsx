import type { Metadata } from "next";
import type { ReactNode } from "react";

import { THEME_BOOT_SCRIPT } from "@/components/theme";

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
    // Soma App is the default theme; the boot script applies it (or a stored
    // choice) before the first paint, which is why React may see a data-theme
    // it did not render.
    <html lang="en" className="h-full antialiased" suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: THEME_BOOT_SCRIPT }} />
      </head>
      <body className="min-h-full bg-canvas text-ink">{children}</body>
    </html>
  );
}
