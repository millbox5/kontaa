/**
 * Presentational primitives for the panel.
 *
 * One token set (app/globals.css) drives both themes: borderless cards on
 * layered surfaces, a muted text hierarchy, and soft blue/cyan accents for
 * the actions that matter. Pages compose these and never name raw colours.
 */

import {
  Children,
  cloneElement,
  isValidElement,
  type ButtonHTMLAttributes,
  type InputHTMLAttributes,
  type ReactNode,
  type SelectHTMLAttributes,
  type TextareaHTMLAttributes,
} from "react";

import { BentoCard } from "@/components/effects/magic-bento";

type ButtonTone = "primary" | "default" | "danger" | "quiet";

const BUTTON_BASE =
  "inline-flex min-h-[40px] items-center justify-center gap-2 rounded-[10px] px-4 text-[14px] font-semibold transition-all duration-150 active:scale-[0.98] disabled:pointer-events-none disabled:opacity-45";

const BUTTON_TONES: Record<ButtonTone, string> = {
  primary: "bg-brand text-white hover:bg-brand-hover",
  default:
    "bg-surface-alt text-ink ring-1 ring-line hover:bg-surface-raised hover:ring-line-strong",
  danger: "bg-danger/12 text-danger ring-1 ring-danger/25 hover:bg-danger/20",
  quiet: "bg-transparent text-ink-soft hover:bg-surface-alt hover:text-ink",
};

export function Button({
  tone = "default",
  className = "",
  ...rest
}: ButtonHTMLAttributes<HTMLButtonElement> & { tone?: ButtonTone }) {
  return <button {...rest} className={`${BUTTON_BASE} ${BUTTON_TONES[tone]} ${className}`} />;
}

export function LinkButton({
  href,
  tone = "default",
  className = "",
  children,
}: {
  href: string;
  tone?: ButtonTone;
  className?: string;
  children: ReactNode;
}) {
  return (
    <a href={href} className={`${BUTTON_BASE} ${BUTTON_TONES[tone]} ${className}`}>
      {children}
    </a>
  );
}

/** The title block every page opens with. */
export function PageHeader({
  title,
  description,
  eyebrow,
  actions,
}: {
  title: string;
  description?: ReactNode;
  eyebrow?: string;
  actions?: ReactNode;
}) {
  return (
    <header className="flex flex-wrap items-end justify-between gap-4">
      <div className="min-w-0">
        {eyebrow ? (
          <p className="mb-1 text-[12px] font-medium uppercase tracking-[0.14em] text-primary">
            {eyebrow}
          </p>
        ) : null}
        <h1 className="text-[28px] font-bold leading-tight text-ink">{title}</h1>
        {description ? (
          <p className="mt-1.5 max-w-3xl text-[14px] text-ink-soft">{description}</p>
        ) : null}
      </div>
      {actions ? <div className="flex flex-wrap gap-2">{actions}</div> : null}
    </header>
  );
}

/** A titled card: the panel's main building block. */
export function Panel({
  title,
  description,
  actions,
  children,
}: {
  title: string;
  description?: string;
  actions?: ReactNode;
  children: ReactNode;
}) {
  return (
    <section className="relative isolate overflow-hidden rounded-[14px] bg-surface shadow-card ring-1 ring-card-bd">
      <span aria-hidden className="admin-grid pointer-events-none absolute inset-0" />
      <header className="relative z-10 flex flex-wrap items-start justify-between gap-3 px-5 pt-5 pb-3">
        <div className="min-w-0">
          <h2 className="text-[16px] font-bold leading-tight text-ink">{title}</h2>
          {description ? (
            <p className="mt-1 max-w-prose text-[13px] text-ink-soft">{description}</p>
          ) : null}
        </div>
        {actions ? <div className="flex flex-wrap gap-2">{actions}</div> : null}
      </header>
      <div className="relative z-10 px-5 pb-5">{children}</div>
    </section>
  );
}

/** A headline number with a label, and an optional note under it. */
export type StatTone =
  | "primary"
  | "success"
  | "warning"
  | "danger"
  | "info"
  | "green"
  | "orange"
  | "purple"
  | "blue";

export function StatCard({
  label,
  value,
  note,
  tone = "primary",
  icon,
}: {
  label: string;
  value: ReactNode;
  note?: ReactNode;
  tone?: StatTone;
  icon?: ReactNode;
}) {
  const tint: Record<StatTone, string> = {
    primary: "bg-primary/12 text-primary",
    success: "bg-success/12 text-success",
    warning: "bg-warning/12 text-warning",
    danger: "bg-danger/12 text-danger",
    info: "bg-primary-2/12 text-primary-2",
    green: "bg-success/12 text-success",
    orange: "bg-warning/12 text-warning",
    purple: "bg-violet/12 text-violet",
    blue: "bg-info/12 text-info",
  };
  return (
    <BentoCard
      className={`stat-card stat-card--${tone} group h-full rounded-[14px] bg-surface p-5 shadow-card ring-1 ring-card-bd transition-colors hover:ring-card-bd-hover`}
    >
      <span aria-hidden className="admin-grid pointer-events-none absolute inset-0 -z-10" />
      <div className="flex items-start justify-between gap-3">
        <p className="text-[12px] font-medium uppercase tracking-[0.12em] text-ink-faint">{label}</p>
        {icon ? (
          <span className={`grid size-8 place-items-center rounded-[10px] ${tint[tone]}`}>{icon}</span>
        ) : null}
      </div>
      <p className="stat-card__value mt-3 font-[family-name:var(--font-display)] text-[30px] font-bold leading-none">
        {value}
      </p>
      {note ? <p className="mt-2 text-[12px] text-ink-soft">{note}</p> : null}
    </BentoCard>
  );
}

export function Field({
  label,
  hint,
  error,
  children,
}: {
  label: string;
  hint?: string;
  error?: string;
  children: ReactNode;
}) {
  return (
    <label className="block">
      <span className="mb-1.5 block text-[12px] font-medium text-ink-soft">{label}</span>
      {children}
      {hint && !error ? <span className="mt-1 block text-[12px] text-ink-faint">{hint}</span> : null}
      {error ? <span className="mt-1 block text-[12px] text-danger">{error}</span> : null}
    </label>
  );
}

const CONTROL =
  "w-full min-h-[40px] rounded-[10px] bg-inset px-3 text-[14px] text-ink ring-1 ring-line outline-none transition-shadow placeholder:text-ink-faint hover:ring-line-strong focus:ring-2 focus:ring-primary/70";

export function Input({ className = "", ...rest }: InputHTMLAttributes<HTMLInputElement>) {
  return <input {...rest} className={`${CONTROL} ${className}`} />;
}

export function Textarea({
  className = "",
  ...rest
}: TextareaHTMLAttributes<HTMLTextAreaElement>) {
  return <textarea {...rest} className={`${CONTROL} min-h-[88px] py-2 ${className}`} />;
}

export function Select({
  className = "",
  children,
  ...rest
}: SelectHTMLAttributes<HTMLSelectElement>) {
  return (
    <select {...rest} className={`${CONTROL} bg-dropdown ${className}`}>
      {children}
    </select>
  );
}

/**
 * Adds the header text to every cell so the stacked mobile layout can label
 * each value. Cloning keeps the table call sites unchanged.
 */
function labelledRows(children: ReactNode, head: string[]): ReactNode {
  return Children.map(children, (row) => {
    if (!isValidElement<{ children?: ReactNode }>(row)) return row;
    const cells = Children.map(row.props.children, (cell, index) => {
      if (!isValidElement<{ label?: string }>(cell)) return cell;
      return cloneElement(cell, { label: head[index] ?? "" });
    });
    return cloneElement(row, undefined, cells);
  });
}

/** Compact data table: rows above XL, labelled cards below it. */
export function Table({ head, children }: { head: string[]; children: ReactNode }) {
  return (
    <div className="-mx-5 overflow-x-auto max-xl:mx-0 max-xl:overflow-visible">
      <table className="w-full border-collapse text-left text-[13.5px] max-xl:block">
        <thead className="max-xl:hidden">
          <tr>
            {head.map((cell, index) => (
              <th
                key={index}
                className="whitespace-nowrap border-b border-divider px-5 py-2.5 text-[11.5px] font-medium uppercase tracking-[0.1em] text-ink-faint"
              >
                {cell}
              </th>
            ))}
          </tr>
        </thead>
        <tbody className="max-xl:block">{labelledRows(children, head)}</tbody>
      </table>
    </div>
  );
}

export function Row({ children }: { children: ReactNode }) {
  return (
    <tr className="border-b border-divider transition-colors last:border-0 hover:bg-surface-raised/60 max-xl:mb-2.5 max-xl:block max-xl:rounded-[12px] max-xl:border-0 max-xl:bg-surface-alt/50 max-xl:p-3 max-xl:ring-1 max-xl:ring-line max-xl:last:mb-0">
      {children}
    </tr>
  );
}

export function Cell({
  children,
  className = "",
  label,
}: {
  children: ReactNode;
  className?: string;
  label?: string;
}) {
  return (
    <td
      data-label={label}
      className={`px-5 py-3 align-middle max-xl:flex max-xl:items-start max-xl:justify-between max-xl:gap-4 max-xl:border-0 max-xl:px-0 max-xl:py-1 max-xl:text-right max-xl:first:block max-xl:first:pb-2 max-xl:first:text-left ${
        label
          ? "max-xl:before:shrink-0 max-xl:before:text-left max-xl:before:text-[10.5px] max-xl:before:font-medium max-xl:before:uppercase max-xl:before:tracking-[0.1em] max-xl:before:text-ink-faint max-xl:before:content-[attr(data-label)] max-xl:first:before:hidden"
          : ""
      } ${className}`}
    >
      {children}
    </td>
  );
}

type PillTone = "active" | "revoked" | "pending" | "neutral";

const PILL_TONES: Record<PillTone, { chip: string; dot: string }> = {
  active: { chip: "bg-success/12 text-success ring-success/25", dot: "bg-success" },
  revoked: { chip: "bg-danger/12 text-danger ring-danger/25", dot: "bg-danger" },
  pending: { chip: "bg-warning/12 text-warning ring-warning/25", dot: "bg-warning" },
  neutral: { chip: "bg-surface-alt text-ink-soft ring-line", dot: "bg-ink-faint" },
};

/** A status chip with a coloured dot. */
export function Pill({ tone, children }: { tone: PillTone; children: ReactNode }) {
  const style = PILL_TONES[tone];
  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-[12px] font-medium capitalize ring-1 ${style.chip}`}
    >
      <span className={`size-1.5 rounded-full ${style.dot}`} aria-hidden />
      {children}
    </span>
  );
}

/** Maps a status string to a pill tone without inventing a colour per screen. */
export function pillTone(status: string): PillTone {
  switch (status) {
    case "active":
    case "paid":
    case "ok":
      return "active";
    case "suspended":
    case "pending":
      return "pending";
    case "revoked":
    case "failed":
    case "expired":
      return "revoked";
    default:
      return "neutral";
  }
}

export function Empty({ children }: { children: ReactNode }) {
  return (
    <div className="rounded-[12px] border border-dashed border-line px-4 py-8 text-center text-[13.5px] text-ink-soft">
      {children}
    </div>
  );
}

/** A labelled fact. */
export function Detail({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-divider py-2.5 last:border-0">
      <dt className="text-[12px] text-ink-faint">{label}</dt>
      <dd className="text-right text-[13.5px] break-words text-ink">{children}</dd>
    </div>
  );
}

export function Notice({
  tone = "neutral",
  children,
}: {
  tone?: "error" | "ok" | "neutral";
  children: ReactNode;
}) {
  const classes =
    tone === "error"
      ? "bg-danger/10 text-danger ring-danger/20"
      : tone === "ok"
        ? "bg-success/10 text-success ring-success/20"
        : "bg-surface-alt text-ink-soft ring-line";
  return <p className={`rounded-[12px] px-4 py-3 text-[13.5px] ring-1 ${classes}`}>{children}</p>;
}
