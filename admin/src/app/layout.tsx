import type { Metadata } from "next";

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

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className="h-full antialiased">
      <body className="min-h-full bg-canvas text-ink">{children}</body>
    </html>
  );
}
