"use client";

import Image from "next/image";
import { useState } from "react";
import {
  ArrowLeftRight,
  ClipboardCheck,
  FileBarChart,
  LayoutDashboard,
  Package,
} from "lucide-react";

import Reveal from "@/components/Reveal";

const SCREENS = [
  {
    key: "dashboard",
    icon: LayoutDashboard,
    label: "Dashboard",
    copy: "Stock value, low-stock items and sync status at a glance.",
    image: "/screenshots/02-dashboard.webp",
    alt: "Kontaa dashboard with stock value, low stock and users",
  },
  {
    key: "inventory",
    icon: Package,
    label: "Inventory",
    copy: "Search by name, code or barcode and filter by category.",
    image: "/screenshots/03-inventory.webp",
    alt: "Kontaa inventory list with items, categories and stock levels",
  },
  {
    key: "movements",
    icon: ArrowLeftRight,
    label: "Stock movements",
    copy: "Every receipt and issue, with the quantity and reason.",
    image: "/screenshots/04-stock-movements.webp",
    alt: "Kontaa stock movements screen showing received and issued quantities",
  },
  {
    key: "requisitions",
    icon: ClipboardCheck,
    label: "Requisitions",
    copy: "Request, approve and issue — with the full chain visible.",
    image: "/screenshots/12-requisition-approvals.webp",
    alt: "Kontaa requisition approvals screen",
  },
  {
    key: "reports",
    icon: FileBarChart,
    label: "Reports",
    copy: "Choose a term or year and export to PDF or Excel.",
    image: "/screenshots/06-reports.webp",
    alt: "Kontaa reports screen with date ranges and PDF and Excel export buttons",
  },
];

export default function ProductTour() {
  const [active, setActive] = useState(SCREENS[0]);

  return (
    <section id="product" className="section scroll-mt-20 border-y border-line bg-surface">
      <div className="shell">
        <Reveal className="mx-auto max-w-2xl text-center">
          <span className="eyebrow eyebrow--dark">Product tour</span>
          <h2 className="heading mt-5">
            Every screen is
            <br />
            <span className="text-brand-blue">the real app.</span>
          </h2>
          <p className="lede mx-auto mt-5 max-w-xl">
            This is not a concept. Pick a screen and look at the same interface your storekeeper will use.
          </p>
        </Reveal>

        <div className="mt-12 grid grid-cols-1 gap-8 lg:grid-cols-12 lg:gap-10">
          <Reveal className="lg:col-span-4">
            <div role="tablist" aria-label="Product screens" className="flex gap-2 overflow-x-auto pb-2 lg:flex-col lg:overflow-visible lg:pb-0">
              {SCREENS.map((screen) => {
                const Icon = screen.icon;
                const selected = screen.key === active.key;
                return (
                  <button
                    key={screen.key}
                    type="button"
                    role="tab"
                    aria-selected={selected}
                    aria-controls="screen-panel"
                    className={`tour-tab shrink-0 lg:w-full${selected ? " is-active" : ""}`}
                    onClick={() => setActive(screen)}
                  >
                    <span className="tour-tab__icon">
                      <Icon size={16} strokeWidth={2} aria-hidden="true" />
                    </span>
                    <span className="min-w-[168px] lg:min-w-0">
                      <span className="block text-[15px] font-extrabold tracking-[-0.01em] text-ink">
                        {screen.label}
                      </span>
                      <span className="mt-1 block text-[12.5px] leading-snug text-muted">{screen.copy}</span>
                    </span>
                  </button>
                );
              })}
            </div>
          </Reveal>

          <Reveal delay={120} className="lg:col-span-8">
            <div
              id="screen-panel"
              role="tabpanel"
              aria-label={active.label}
              className="tour-frame"
            >
              <div className="tour-frame__bar">
                <span>
                  kontaa <span className="text-white/25">/</span> {active.label}
                </span>
                <span className="flex items-center gap-2 text-brand-green">
                  <span className="pulse-dot" aria-hidden="true" />
                  Synced
                </span>
              </div>
              <div key={active.key} className="tour-shot">
                <a
                  href={active.image}
                  target="_blank"
                  rel="noreferrer"
                  aria-label={`Open the ${active.label} screenshot at full size`}
                >
                  <Image
                    src={active.image}
                    alt={active.alt}
                    width={1600}
                    height={1000}
                    sizes="(min-width: 1024px) 760px, 100vw"
                  />
                </a>
              </div>
            </div>

            <div className="mt-3 flex flex-wrap items-center justify-between gap-2 px-1">
              <a
                href={active.image}
                target="_blank"
                rel="noreferrer"
                className="mono text-[9px] uppercase tracking-[0.16em] text-faint underline decoration-line underline-offset-4 transition-colors hover:text-ink"
                aria-label={`Open the ${active.label} screenshot at full size`}
              >
                Real screenshots · Open full size ↗
              </a>
              <p className="mono text-[9px] uppercase tracking-[0.16em] text-faint">
                Windows desktop build
              </p>
            </div>
          </Reveal>
        </div>
      </div>
    </section>
  );
}
