/**
 * The panel's icon set: Lucide-style strokes drawn inline, so no icon package
 * ships to the browser. Every icon inherits the text colour.
 */

import type { SVGProps } from "react";

export type IconName =
  | "overview"
  | "licence"
  | "plans"
  | "payments"
  | "releases"
  | "schools"
  | "accounts"
  | "devices"
  | "backups"
  | "sun"
  | "moon"
  | "menu"
  | "close"
  | "logout"
  | "server"
  | "activity"
  | "check"
  | "alert"
  | "users"
  | "card";

const PATHS: Record<IconName, string[]> = {
  overview: ["M3 3h7v9H3z", "M14 3h7v5h-7z", "M14 12h7v9h-7z", "M3 16h7v5H3z"],
  licence: [
    "M15 7a2 2 0 1 0 0 .01",
    "M21 2l-9.6 9.6",
    "M15.5 7.5l3 3L22 7l-3-3",
    "M7.5 21a5.5 5.5 0 1 0 0-11 5.5 5.5 0 0 0 0 11z",
  ],
  plans: ["M12 2l9 5-9 5-9-5 9-5z", "M3 12l9 5 9-5", "M3 17l9 5 9-5"],
  payments: ["M2 6h20v12H2z", "M2 10h20", "M6 15h4"],
  releases: ["M12 3v12", "M7 10l5 5 5-5", "M5 21h14"],
  schools: ["M3 21h18", "M5 21V10l7-5 7 5v11", "M9 21v-6h6v6"],
  accounts: [
    "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2",
    "M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
    "M22 11h-6",
  ],
  devices: ["M4 5h16v11H4z", "M2 20h20", "M9 16v4", "M15 16v4"],
  backups: [
    "M12 3c4.97 0 9 1.34 9 3s-4.03 3-9 3-9-1.34-9-3 4.03-3 9-3z",
    "M3 6v6c0 1.66 4.03 3 9 3s9-1.34 9-3V6",
    "M3 12v6c0 1.66 4.03 3 9 3s9-1.34 9-3v-6",
  ],
  sun: [
    "M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
    "M12 2v2",
    "M12 20v2",
    "M4.93 4.93l1.41 1.41",
    "M17.66 17.66l1.41 1.41",
    "M2 12h2",
    "M20 12h2",
    "M4.93 19.07l1.41-1.41",
    "M17.66 6.34l1.41-1.41",
  ],
  moon: ["M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"],
  menu: ["M3 6h18", "M3 12h18", "M3 18h18"],
  close: ["M18 6L6 18", "M6 6l12 12"],
  logout: ["M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4", "M16 17l5-5-5-5", "M21 12H9"],
  server: ["M3 4h18v7H3z", "M3 13h18v7H3z", "M7 7.5h.01", "M7 16.5h.01"],
  activity: ["M22 12h-4l-3 9L9 3l-3 9H2"],
  check: ["M20 6L9 17l-5-5"],
  alert: ["M12 9v4", "M12 17h.01", "M10.3 3.9L1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"],
  users: [
    "M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2",
    "M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z",
    "M23 21v-2a4 4 0 0 0-3-3.87",
    "M16 3.13a4 4 0 0 1 0 7.75",
  ],
  card: ["M3 5h18v14H3z", "M3 9h18"],
};

export function Icon({
  name,
  size = 16,
  ...rest
}: { name: IconName; size?: number } & Omit<SVGProps<SVGSVGElement>, "name">) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden
      {...rest}
    >
      {PATHS[name].map((d) => (
        <path key={d} d={d} />
      ))}
    </svg>
  );
}
