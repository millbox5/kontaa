import {
  ArrowLeftRight,
  ClipboardCheck,
  FileBarChart,
  Package,
  ShieldCheck,
} from "lucide-react";

import Reveal from "@/components/Reveal";

const STATS = [
  { label: "Items", value: "12" },
  { label: "Units on hand", value: "1,002" },
  { label: "Stock value", value: "RWF 1.14M" },
  { label: "Low stock", value: "9", alert: true },
];

const CARDS = [
  {
    icon: ArrowLeftRight,
    index: "02 / MOVEMENTS",
    title: "Receive and issue in one tap.",
    copy: "Every in and out is recorded against the item, the department and the person who did it. Stock counts stay honest without a single spreadsheet.",
  },
  {
    icon: ClipboardCheck,
    index: "03 / REQUISITIONS",
    title: "Approvals that follow your chain.",
    copy: "Staff ask, the department approves, the store issues. Everyone sees the same request and where it is stuck.",
  },
  {
    icon: FileBarChart,
    index: "04 / REPORTS",
    title: "Reports for any term or year.",
    copy: "Stock value, movements and consumption, ready as PDF or Excel when the district office asks.",
  },
  {
    icon: ShieldCheck,
    index: "05 / ACCESS",
    title: "Roles, users and a full audit trail.",
    copy: "Admins, storekeepers and department approvers each see what they need. Sensitive actions are written down.",
  },
];

export default function Features() {
  return (
    <section id="features" className="section scroll-mt-20 bg-canvas">
      <div className="shell">
        <div className="flex flex-col gap-6 md:flex-row md:items-end md:justify-between">
          <Reveal className="max-w-2xl">
            <span className="eyebrow eyebrow--dark">Everything in one place</span>
            <h2 className="heading mt-5">
              Run the store
              <br />
              <span className="text-brand-blue">without the paperwork.</span>
            </h2>
          </Reveal>
          <Reveal delay={120} className="max-w-md">
            <p className="lede">
              Stock, movements, requests, suppliers and reports all speak to each other — so nobody has to
              reconcile two sets of books.
            </p>
          </Reveal>
        </div>

        <div className="mt-12 grid grid-cols-1 gap-4 md:grid-cols-12">
          <Reveal className="md:col-span-8">
            <article className="feature-card h-full">
              <div className="flex items-start justify-between gap-4">
                <span className="icon-tile">
                  <Package size={20} strokeWidth={2} aria-hidden="true" />
                </span>
                <span className="feature-card__index">01 / INVENTORY</span>
              </div>
              <h3 className="feature-card__title text-[1.55rem]">Everything the store touches.</h3>
              <p className="feature-card__copy max-w-xl">
                Items, categories, departments and units in one register. See what you have, what it is worth
                and what is about to run out.
              </p>

              <div className="mt-8 grid grid-cols-2 gap-2 sm:grid-cols-4">
                {STATS.map((stat) => (
                  <div key={stat.label} className={`stat-tile${stat.alert ? " stat-tile--alert" : ""}`}>
                    <p className="stat-tile__label">{stat.label}</p>
                    <p className="stat-tile__value">{stat.value}</p>
                  </div>
                ))}
              </div>

              <div className="mt-5 flex flex-wrap items-center gap-2">
                {["Cleaning & hygiene", "Food & kitchen", "Stationery", "ICT & electronics"].map((tag) => (
                  <span key={tag} className="chip !py-2 !text-[9px]">
                    {tag}
                  </span>
                ))}
                <span className="mono text-[9px] uppercase tracking-[0.16em] text-faint">+5 more</span>
              </div>
            </article>
          </Reveal>

          {CARDS.map(({ icon: Icon, index, title, copy }, position) => (
            <Reveal key={index} delay={80 + position * 60} className="md:col-span-4">
              <article className="feature-card h-full">
                <div className="flex items-start justify-between gap-4">
                  <span className={`icon-tile${position > 1 ? " icon-tile--green" : ""}`}>
                    <Icon size={20} strokeWidth={2} aria-hidden="true" />
                  </span>
                  <span className="feature-card__index">{index}</span>
                </div>
                <h3 className="feature-card__title">{title}</h3>
                <p className="feature-card__copy">{copy}</p>
              </article>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  );
}
