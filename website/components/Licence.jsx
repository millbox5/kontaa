import Image from "next/image";
import { ArrowUpRight, Check, KeyRound, ShieldCheck } from "lucide-react";

import Reveal from "@/components/Reveal";

const INCLUDED = [
  "One licence per school, with seats for your team.",
  "Basic, Standard and Premium plans to fit the school.",
  "Renew with MTN MoMo or Airtel Money — it turns on by itself.",
  "Signed keys verified on the device, with no account required.",
];

export default function Licence() {
  return (
    <section id="licence" className="section scroll-mt-20 bg-canvas">
      <div className="shell">
        <div className="grid grid-cols-1 items-center gap-12 lg:grid-cols-12 lg:gap-16">
          <Reveal className="lg:col-span-6">
            <span className="eyebrow eyebrow--dark">Licensing</span>
            <h2 className="heading mt-5">
              A licence that works
              <br />
              <span className="text-brand-blue">without a signal.</span>
            </h2>
            <p className="lede mt-5 max-w-lg">
              Buy once for the school, activate on the device, and let staff get on with the term. No
              always-on account, no cloud dependency, no support call to renew.
            </p>

            <ul className="mt-8 space-y-4">
              {INCLUDED.map((item) => (
                <li key={item} className="check-row">
                  <Check size={17} strokeWidth={2.4} aria-hidden="true" />
                  <span>{item}</span>
                </li>
              ))}
            </ul>

            <div className="mt-9 flex flex-col gap-3 sm:flex-row sm:items-center">
              <a href="#contact" className="btn btn--blue">
                Request a licence
                <ArrowUpRight className="btn__icon" aria-hidden="true" />
              </a>
              <a href="#faq" className="btn btn--outline">
                How activation works
              </a>
            </div>
          </Reveal>

          <Reveal delay={140} className="lg:col-span-6">
            <div className="licence-card">
              <div className="flex items-start justify-between gap-6">
                <div className="flex items-center gap-3">
                  <Image src="/logo.webp" alt="" width={180} height={203} className="h-10 w-10 object-contain" />
                  <div>
                    <p className="font-display text-[20px] font-bold tracking-[-0.05em] text-white">kontaa</p>
                    <p className="mono mt-1 text-[8px] uppercase tracking-[0.2em] text-white/45">
                      School licence
                    </p>
                  </div>
                </div>
                <span className="status-active">
                  <span className="pulse-dot" aria-hidden="true" />
                  Active
                </span>
              </div>

              <div className="mt-10">
                <p className="mono text-[8px] uppercase tracking-[0.18em] text-white/40">Licensed to</p>
                <p className="font-display mt-2 text-[24px] font-semibold tracking-[-0.03em] text-white">
                  Busasamana TSS
                </p>
              </div>

              <div className="mt-7">
                <p className="mono text-[8px] uppercase tracking-[0.18em] text-white/40">Licence key</p>
                <div className="licence-key mt-2">
                  <span className="flex items-center gap-3">
                    <KeyRound size={15} className="text-brand-green" aria-hidden="true" />
                    KONTAA-••••-••••-••••
                  </span>
                  <ShieldCheck size={16} className="text-brand-green" aria-hidden="true" />
                </div>
              </div>

              <div className="mt-7 grid grid-cols-3 gap-3 border-t border-white/10 pt-5">
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.16em] text-white/35">Plan</p>
                  <p className="mt-1 text-[14px] font-extrabold text-white">Standard</p>
                </div>
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.16em] text-white/35">Seats</p>
                  <p className="mt-1 text-[14px] font-extrabold text-white">12</p>
                </div>
                <div>
                  <p className="mono text-[8px] uppercase tracking-[0.16em] text-white/35">Checks</p>
                  <p className="mt-1 text-[14px] font-extrabold text-white">Offline</p>
                </div>
              </div>

              <p className="mono mt-6 flex items-center gap-2 text-[8px] uppercase tracking-[0.16em] text-white/35">
                <ShieldCheck size={12} className="text-brand-green" aria-hidden="true" />
                Ed25519 signed · verified on device
              </p>
            </div>

            <div className="mt-4 grid grid-cols-2 gap-2">
              <div className="border border-line bg-surface px-4 py-3">
                <p className="mono text-[8px] uppercase tracking-[0.16em] text-faint">Mobile money</p>
                <p className="mt-1 text-[13px] font-extrabold text-ink">MTN MoMo · Airtel</p>
              </div>
              <div className="border border-line bg-surface px-4 py-3">
                <p className="mono text-[8px] uppercase tracking-[0.16em] text-faint">Activation</p>
                <p className="mt-1 text-[13px] font-extrabold text-ink">On the device</p>
              </div>
            </div>
          </Reveal>
        </div>
      </div>
    </section>
  );
}
