import { ArrowUpRight, Smartphone, ShieldCheck, WifiOff } from "lucide-react";

import Reveal from "@/components/Reveal";

export default function ContactCta() {
  return (
    <section id="contact" className="scroll-mt-20 pb-20 pt-4 md:pb-28">
      <div className="shell">
        <Reveal>
          <div className="cta-panel px-6 py-10 md:px-12 md:py-14 lg:px-16">
            <div className="relative z-10 grid grid-cols-1 items-end gap-10 lg:grid-cols-12">
              <div className="lg:col-span-8">
                <span className="eyebrow eyebrow--light">Get started</span>
                <h2 className="heading mt-5 text-white">
                  Put the store room
                  <br />
                  <span className="text-brand-green">in order.</span>
                </h2>
                <p className="mt-5 max-w-xl text-[17px] leading-relaxed text-white/65">
                  Set up the school, load the shelves and let the storekeeper get to work. Kontaa is ready
                  before the next delivery arrives.
                </p>

                <div className="mt-7 flex flex-wrap gap-x-6 gap-y-3">
                  <span className="flex items-center gap-2 text-[12px] text-white/55">
                    <WifiOff size={14} className="text-brand-green" aria-hidden="true" />
                    Works offline
                  </span>
                  <span className="flex items-center gap-2 text-[12px] text-white/55">
                    <Smartphone size={14} className="text-brand-green" aria-hidden="true" />
                    MTN MoMo & Airtel Money
                  </span>
                  <span className="flex items-center gap-2 text-[12px] text-white/55">
                    <ShieldCheck size={14} className="text-brand-green" aria-hidden="true" />
                    Offline licence checks
                  </span>
                </div>
              </div>

              <div className="lg:col-span-4">
                <div className="border border-white/20 bg-white/[0.06] p-6">
                  <p className="mono text-[9px] uppercase tracking-[0.18em] text-white/45">Talk to the team</p>
                  <p className="mt-3 text-[15px] leading-relaxed text-white/70">
                    Request a licence or ask for a walkthrough with your school&apos;s data.
                  </p>
                  <a
                    href="https://kontaa.service.kaascan.com"
                    target="_blank"
                    rel="noreferrer"
                    className="btn btn--green mt-5 w-full"
                  >
                    Get Kontaa
                    <ArrowUpRight className="btn__icon" aria-hidden="true" />
                  </a>
                  <p className="mono mt-4 text-center text-[8px] uppercase tracking-[0.16em] text-white/35">
                    kontaa.service.kaascan.com
                  </p>
                </div>
              </div>
            </div>
          </div>
        </Reveal>
      </div>
    </section>
  );
}
