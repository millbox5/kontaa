"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

export interface NavItem {
  href: string;
  label: string;
  hint: string;
}

/**
 * The sidebar links, with the current section marked. A server component cannot
 * know the pathname, so only this list is client-side.
 */
export function SideNav({ items }: { items: NavItem[] }) {
  const pathname = usePathname();
  return (
    <nav className="flex-1">
      {items.map((item) => {
        const active = pathname === item.href || pathname.startsWith(`${item.href}/`);
        return (
          <Link
            key={item.href}
            href={item.href}
            aria-current={active ? "page" : undefined}
            className={`block border-b border-line px-4 py-3 hover:bg-surface-alt ${
              active ? "border-l-[3px] border-l-primary bg-surface-alt" : "border-l-[3px] border-l-transparent"
            }`}
          >
            <span className="block text-[15px] font-medium">{item.label}</span>
            <span className="block text-[13px] text-ink-faint">{item.hint}</span>
          </Link>
        );
      })}
    </nav>
  );
}
