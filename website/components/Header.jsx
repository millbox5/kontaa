"use client";

import Image from "next/image";
import { useEffect, useState } from "react";
import { ArrowUpRight, Menu, X } from "lucide-react";

const LINKS = [
  { href: "#product", label: "Product" },
  { href: "#features", label: "Features" },
  { href: "#offline", label: "Offline" },
  { href: "#licence", label: "Licence" },
  { href: "#faq", label: "FAQ" },
];

export default function Header() {
  const [scrolled, setScrolled] = useState(false);
  const [open, setOpen] = useState(false);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  useEffect(() => {
    if (!open) return undefined;
    const previous = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.body.style.overflow = previous;
    };
  }, [open]);

  return (
    <header className={`site-header${scrolled || open ? " is-scrolled" : ""}`}>
      <div className="shell flex h-[72px] items-center justify-between gap-6">
        <a href="#top" className="flex items-center gap-3" aria-label="Kontaa home">
          <Image src="/logo.webp" alt="" width={180} height={203} priority className="h-9 w-9 object-contain" />
          <span className="leading-none">
            <span className="font-display block text-[21px] font-bold tracking-[-0.05em] text-white">kontaa</span>
            <span className="mono mt-1 hidden text-[8px] uppercase tracking-[0.2em] text-white/45 sm:block">
              Rwandan Schools · Stock
            </span>
          </span>
        </a>

        <nav className="hidden items-center gap-8 lg:flex" aria-label="Primary">
          {LINKS.map((link) => (
            <a key={link.href} href={link.href} className="site-nav-link">
              {link.label}
            </a>
          ))}
        </nav>

        <div className="hidden items-center gap-4 lg:flex">
          <a href="#contact" className="text-[13px] font-medium text-white/60 transition-colors hover:text-white">
            Talk to us
          </a>
          <a href="#licence" className="btn btn--green !min-h-[44px] !px-5 !text-[13px]">
            Get Kontaa
            <ArrowUpRight className="btn__icon" aria-hidden="true" />
          </a>
        </div>

        <button
          type="button"
          className="grid h-10 w-10 place-items-center border border-white/15 text-white lg:hidden"
          aria-expanded={open}
          aria-controls="mobile-menu"
          aria-label={open ? "Close menu" : "Open menu"}
          onClick={() => setOpen((value) => !value)}
        >
          {open ? <X size={19} aria-hidden="true" /> : <Menu size={19} aria-hidden="true" />}
        </button>
      </div>

      {open && (
        <div id="mobile-menu" className="mobile-menu lg:hidden">
          <nav className="shell flex flex-col gap-1 py-5" aria-label="Mobile">
            {LINKS.map((link) => (
              <a
                key={link.href}
                href={link.href}
                onClick={() => setOpen(false)}
                className="border-b border-white/8 py-4 text-[17px] font-extrabold tracking-[-0.02em] text-white/85"
              >
                {link.label}
              </a>
            ))}
            <a href="#licence" onClick={() => setOpen(false)} className="btn btn--green mt-5 w-full">
              Get Kontaa
              <ArrowUpRight className="btn__icon" aria-hidden="true" />
            </a>
          </nav>
        </div>
      )}
    </header>
  );
}
