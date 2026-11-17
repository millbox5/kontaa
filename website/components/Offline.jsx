import { Database, RefreshCw, Wifi, WifiOff } from "lucide-react";

import Reveal from "@/components/Reveal";
import PatternWaves from "@/components/reactbits/PatternWaves";

const STEPS = [
  {
    icon: Database,
    num: "01",
    title: "Work on the device first.",
    copy: "Receive, issue and approve without waiting for a network. A local database keeps every action instant.",
  },
  {
    icon: RefreshCw,
    num: "02",
    title: "Sync when the server is there.",
    copy: "Back on the school network, devices push and pull changes in the background — no export, no re-entry.",
  },
  {
    icon: WifiOff,
    num: "03",
    title: "Nothing gets lost in between.",
    copy: "Waiting items are visible on the dashboard, so a dropped connection never becomes a missing record.",
  },
];

export default function Offline() {
  return (
    <section id="offline" className="offline section scroll-mt-20">
      <div className="offline__pattern" aria-hidden="true">
        <PatternWaves
          preset="ocean"
          color="#72BA1D"
          backgroundColor="#03002B"
          opacity={0.65}
          fade="edges"
          spacing={11}
          depth={0.5}
          shine={1}
          contrast={1.2}
          speed={0.42}
          interactive
          cursorSize={60}
          cursorStrength={0.5}
        />
      </div>

      <div className="shell relative z-10">
        <div className="grid grid-cols-1 gap-12 lg:grid-cols-12 lg:gap-16">
          <Reveal className="lg:col-span-5">
            <span className="eyebrow eyebrow--light">Offline-first</span>
            <h2 className="heading mt-5 text-white">
              The network goes down.
              <br />
              <span className="text-brand-green">The store doesn&apos;t.</span>
            </h2>
            <p className="mt-5 max-w-md text-[17px] leading-relaxed text-white/60">
              Kontaa writes to the device first and syncs to the school server when it can. That is the whole
              design — not a fallback mode.
            </p>

            <div className="sync-card mt-8 max-w-md">
              <div className="flex items-center justify-between gap-4">
                <span className="mono text-[9px] uppercase tracking-[0.18em] text-white/40">Sync status</span>
                <span className="status-active">
                  <span className="pulse-dot" aria-hidden="true" />
                  Healthy
                </span>
              </div>
              <div className="mt-5 grid grid-cols-3 gap-4">
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.14em] text-white/35">Waiting</p>
                  <p className="mt-1 text-[20px] font-extrabold tracking-[-0.03em] text-white">0</p>
                </div>
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.14em] text-white/35">Last pull</p>
                  <p className="mt-1 text-[20px] font-extrabold tracking-[-0.03em] text-white">Now</p>
                </div>
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.14em] text-white/35">Devices</p>
                  <p className="mt-1 text-[20px] font-extrabold tracking-[-0.03em] text-white">3</p>
                </div>
              </div>
              <div className="mt-5 flex items-center gap-2 border-t border-white/10 pt-4 text-[11px] text-white/50">
                <Wifi size={13} className="text-brand-green" aria-hidden="true" />
                School server reachable
                <span className="ml-auto mono text-[8px] uppercase tracking-[0.14em] text-white/30">
                  Windows · Android
                </span>
              </div>
            </div>
          </Reveal>

          <div className="grid gap-4 lg:col-span-7">
            {STEPS.map(({ icon: Icon, num, title, copy }, index) => (
              <Reveal key={num} delay={index * 100}>
                <article className="step-card">
                  <div className="flex items-start gap-5">
                    <span className="grid h-12 w-12 shrink-0 place-items-center border border-white/15 bg-white/5 text-brand-green">
                      <Icon size={21} strokeWidth={1.8} aria-hidden="true" />
                    </span>
                    <div>
                      <span className="step-card__num">{num}</span>
                      <h3 className="mt-2 text-[1.25rem] font-extrabold tracking-[-0.02em] text-white">{title}</h3>
                      <p className="mt-2 max-w-lg text-[14.5px] leading-relaxed text-white/58">{copy}</p>
                    </div>
                  </div>
                </article>
              </Reveal>
            ))}

            <Reveal delay={320}>
              <div className="flex flex-wrap items-center gap-x-6 gap-y-3 border border-white/10 px-5 py-4">
                <span className="mono text-[9px] uppercase tracking-[0.16em] text-white/35">Also included</span>
                <span className="flex items-center gap-2 text-[12.5px] text-white/65">
                  <RefreshCw size={13} className="text-brand-green" aria-hidden="true" />
                  Self-updating builds
                </span>
                <span className="flex items-center gap-2 text-[12.5px] text-white/65">
                  <Database size={13} className="text-brand-green" aria-hidden="true" />
                  Per-school backups
                </span>
                <span className="flex items-center gap-2 text-[12.5px] text-white/65">
                  <Wifi size={13} className="text-brand-green" aria-hidden="true" />
                  Device sync status
                </span>
              </div>
            </Reveal>
          </div>
        </div>
      </div>
    </section>
  );
}
