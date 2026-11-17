import Image from "next/image";

const GROUPS = [
  {
    title: "Product",
    links: [
      { href: "#product", label: "Product tour" },
      { href: "#features", label: "Features" },
      { href: "#offline", label: "Offline-first" },
      { href: "#licence", label: "Licensing" },
    ],
  },
  {
    title: "Support",
    links: [
      { href: "#faq", label: "Questions" },
      { href: "#contact", label: "Get Kontaa" },
      { href: "https://kontaa.service.kaascan.com", label: "Service address", external: true },
    ],
  },
  {
    title: "Built for",
    links: [
      { href: "#top", label: "Rwandan schools" },
      { href: "#features", label: "Storekeepers" },
      { href: "#features", label: "Department approvers" },
    ],
  },
];

export default function Footer() {
  return (
    <footer className="border-t-4 border-brand-green bg-hero text-white">
      <div className="shell py-14 md:py-16">
        <div className="grid grid-cols-2 gap-10 md:grid-cols-12">
          <div className="col-span-2 md:col-span-5">
            <a href="#top" className="inline-flex items-center gap-3" aria-label="Kontaa home">
              <Image src="/logo.webp" alt="" width={180} height={203} className="h-11 w-11 object-contain" />
              <span className="leading-none">
                <span className="font-display block text-[25px] font-bold tracking-[-0.05em]">kontaa</span>
                <span className="mono mt-1.5 block text-[8px] uppercase tracking-[0.2em] text-white/40">
                  School stock, under control
                </span>
              </span>
            </a>
            <p className="mt-6 max-w-xs text-[14px] leading-relaxed text-white/50">
              The Rwandan Schools Stock Management System. Inventory, movements, requisitions and reports —
              online or offline.
            </p>
            <div className="mt-6 flex items-center gap-2">
              <span className="h-3 w-3 bg-brand-blue" aria-hidden="true" />
              <span className="h-3 w-3 bg-brand-green" aria-hidden="true" />
              <span className="h-3 w-3 bg-brand-yellow" aria-hidden="true" />
              <span className="mono ml-2 text-[8px] uppercase tracking-[0.16em] text-white/35">
                Kontaa brand system
              </span>
            </div>
          </div>

          <div className="col-span-2 grid grid-cols-2 gap-x-6 gap-y-8 sm:grid-cols-3 md:col-span-7">
            {GROUPS.map((group) => (
              <div key={group.title}>
                <p className="mono text-[9px] uppercase tracking-[0.18em] text-white/35">{group.title}</p>
                <ul className="mt-4 space-y-3">
                  {group.links.map((link) => (
                    <li key={link.label}>
                      <a
                        href={link.href}
                        className="footer-link"
                        {...(link.external ? { target: "_blank", rel: "noreferrer" } : {})}
                      >
                        {link.label}
                      </a>
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </div>
        </div>

        <div className="mt-12 flex flex-col gap-3 border-t border-white/10 pt-6 md:flex-row md:items-center md:justify-between">
          <p className="mono text-[9px] uppercase tracking-[0.14em] text-white/35">
            © {new Date().getFullYear()} Kontaa · Rwandan Schools Stock Management System
          </p>
          <p className="mono text-[9px] uppercase tracking-[0.14em] text-white/35">
            Built with Flutter · Offline-first
          </p>
        </div>
      </div>
    </footer>
  );
}
