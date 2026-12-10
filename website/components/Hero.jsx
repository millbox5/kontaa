import Image from "next/image";
import { ArrowDown, ArrowUpRight, MonitorSmartphone, ShieldCheck, WifiOff } from "lucide-react";

import ElasticMesh from "@/components/reactbits/ElasticMesh";
import PatternWaves from "@/components/reactbits/PatternWaves";

const TRUST = [
  { icon: WifiOff, label: "Works offline" },
  { icon: ShieldCheck, label: "Licence verifies offline" },
  { icon: MonitorSmartphone, label: "Windows & Android" },
];

export default function Hero() {
  return (
    <section id="top" className="hero">
      <div className="hero__pattern" aria-hidden="true">
        <PatternWaves
          preset="silk"
          pattern="dot"
          color="#86e51f"
          backgroundColor="#05050e"
          opacity={1}
          fade="edges"
          fadeSize={0.7}
          spacing={9}
          markSize={0.95}
          depth={1}
          shine={0.95}
          contrast={1.3}
          speed={0.32}
          interactive
          cursorSize={72}
          cursorStrength={0.55}
        />
      </div>
      <div className="hero__glow" aria-hidden="true" />
      <div className="hairline-grid pointer-events-none absolute inset-0 z-[1] opacity-30" aria-hidden="true" />
      <div
        className="pointer-events-none absolute inset-x-0 bottom-0 z-[1] h-40 bg-gradient-to-t from-hero to-transparent"
        aria-hidden="true"
      />

      <div className="shell relative z-10 pb-20 pt-4 md:pb-28">
        <div className="mx-auto max-w-4xl text-center">
          <span className="chip chip--dark">
            <span className="pulse-dot" aria-hidden="true" />
            Built for Rwandan schools
          </span>

          <div className="mesh-stage">
            <ElasticMesh
              text="kontaa"
              fontFamily="Gilroy, sans-serif"
              fontWeight={900}
              color="#ffffff"
              material="balloon"
              inflate={1.05}
              stiffness={0.56}
              wobble={0.62}
              grabRadius={90}
              stretch={0.55}
              press={0.55}
              shadow={0.55}
              intro={false}
              theme="dark"
            />
          </div>

          <h1 className="hero__title">
            School stock,
            <br />
            <span className="text-brand-green">under control.</span>
          </h1>

          <p className="mx-auto mt-6 max-w-2xl text-[17px] leading-relaxed text-white/66 md:text-[19px]">
            Kontaa is the offline-first school stock management system for Rwandan schools. Every item,
            movement and requisition lives in one place — so the store room stops living in a notebook.
          </p>

          <div className="mt-9 flex flex-col items-stretch justify-center gap-3 sm:flex-row sm:items-center">
            <a href="#licence" className="btn btn--green">
              Get Kontaa
              <ArrowUpRight className="btn__icon" aria-hidden="true" />
            </a>
            <a href="#product" className="btn btn--ghost">
              See the product
              <ArrowDown className="btn__icon" aria-hidden="true" />
            </a>
          </div>

          <ul className="mt-9 flex flex-wrap items-center justify-center gap-x-6 gap-y-3">
            {TRUST.map(({ icon: Icon, label }) => (
              <li key={label} className="flex items-center gap-2 text-[12px] font-medium text-white/55">
                <Icon size={14} className="text-brand-green" aria-hidden="true" />
                {label}
              </li>
            ))}
          </ul>
        </div>

        <div className="relative mx-auto mt-14 max-w-[1080px] md:mt-20">
          <div className="hero__float hero__float--sync">
            <span className="pulse-dot" aria-hidden="true" />
            <span>
              <span className="block text-white/85">0 waiting to sync</span>
              <span className="mt-0.5 block text-[8px] text-white/38">Device up to date</span>
            </span>
          </div>
          <div className="hero__float hero__float--value">
            <span className="grid h-8 w-8 place-items-center border border-white/15 text-brand-green">
              <ShieldCheck size={15} aria-hidden="true" />
            </span>
            <span>
              <span className="block text-[8px] text-white/38">Stock value</span>
              <span className="mt-0.5 block text-[12px] tracking-[0.04em] text-white/90">RWF 1,142,000</span>
            </span>
          </div>

          <div className="hero__screen">
            <a
              href="/screenshots/02-dashboard.webp"
              target="_blank"
              rel="noreferrer"
              aria-label="Open the Kontaa dashboard screenshot at full size"
            >
              <Image
                src="/screenshots/02-dashboard.webp"
                alt="The Kontaa dashboard showing items, categories, low stock, stock value and users"
                width={1600}
                height={1000}
                priority
                sizes="(min-width: 1080px) 1080px, 100vw"
              />
            </a>
          </div>

          <div className="mt-3 flex flex-wrap items-center justify-between gap-2 px-1">
            <p className="mono text-[9px] uppercase tracking-[0.18em] text-white/38">
              Live from the app · Dashboard
            </p>
            <p className="mono text-[9px] uppercase tracking-[0.18em] text-white/38">
              Windows · Android · Desktop
            </p>
          </div>
        </div>
      </div>
    </section>
  );
}
