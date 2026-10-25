/**
 * Presentational primitives for the panel.
 *
 * These mirror `lib/features/common/ui.dart` in the Flutter app — the same
 * flat, square, hairline-ruled look — so an operator who uses both does not
 * learn two interfaces. No shadows, no rounded corners, 44px controls.
 */

import type {
  ButtonHTMLAttributes,
  InputHTMLAttributes,
  ReactNode,
  SelectHTMLAttributes,
  TextareaHTMLAttributes,
} from "react";

type ButtonTone = "primary" | "default" | "danger" | "quiet";

const BUTTON_TONES: Record<ButtonTone, string> = {
  primary: "bg-primary text-white border-primary hover:bg-primary-dark",
  default: "bg-surface text-ink border-line hover:border-primary",
  danger: "bg-danger text-white border-danger hover:brightness-95",
  quiet: "bg-transparent text-ink-soft border-transparent hover:text-ink",
};

export function Button({
  tone = "default",
  className = "",
  ...rest
}: ButtonHTMLAttributes<HTMLButtonElement> & { tone?: ButtonTone }) {
  return (
    <button
      {...rest}
      className={`inline-flex min-h-[44px] items-center justify-center gap-2 border px-4 text-[15px] font-medium transition-colors disabled:cursor-not-allowed disabled:border-line disabled:text-ink-faint ${BUTTON_TONES[tone]} ${className}`}
    />
  );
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
    <a
      href={href}
      className={`inline-flex min-h-[44px] items-center justify-center gap-2 border px-4 text-[15px] font-medium transition-colors ${BUTTON_TONES[tone]} ${className}`}
    >
      {children}
    </a>
  );
}

/** A titled block with a hairline rule — the panel’s SectionCard. */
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
    <section className="border border-line bg-surface">
      <header className="flex flex-wrap items-center justify-between gap-3 border-b border-line px-4 py-3">
        <div>
          <h2 className="text-[22px] font-medium leading-tight">{title}</h2>
          {description ? (
            <p className="mt-1 max-w-prose text-[15px] text-ink-soft">{description}</p>
          ) : null}
        </div>
        {actions ? <div className="flex flex-wrap gap-2">{actions}</div> : null}
      </header>
      <div className="p-4">{children}</div>
    </section>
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
      <span className="mb-1 block text-[13px] font-medium uppercase tracking-wide text-ink-soft">
        {label}
      </span>
      {children}
      {hint && !error ? <span className="mt-1 block text-[13px] text-ink-faint">{hint}</span> : null}
      {error ? <span className="mt-1 block text-[13px] text-danger">{error}</span> : null}
    </label>
  );
}

const CONTROL =
  "w-full min-h-[44px] border border-line bg-surface px-3 text-[15px] text-ink placeholder:text-ink-faint focus:border-primary";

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
    <select {...rest} className={`${CONTROL} ${className}`}>
      {children}
    </select>
  );
}

/** Flat, dense table. Header row carries the surface-alt band, like the app. */
export function Table({ head, children }: { head: string[]; children: ReactNode }) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full border-collapse text-left text-[15px]">
        <thead>
          <tr className="bg-surface-alt">
            {head.map((cell) => (
              <th
                key={cell}
                className="border-b border-line px-3 py-2 text-[13px] font-medium uppercase tracking-wide text-ink-soft"
              >
                {cell}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>{children}</tbody>
      </table>
    </div>
  );
}

export function Row({ children }: { children: ReactNode }) {
  return <tr className="border-b border-line last:border-0 hover:bg-surface-alt">{children}</tr>;
}

export function Cell({ children, className = "" }: { children: ReactNode; className?: string }) {
  return <td className={`px-3 py-2 align-middle ${className}`}>{children}</td>;
}

type PillTone = "active" | "revoked" | "pending" | "neutral";

const PILL_TONES: Record<PillTone, string> = {
  active: "border-success text-success",
  revoked: "border-danger text-danger",
  pending: "border-warning text-warning",
  neutral: "border-line text-ink-soft",
};

export function Pill({ tone, children }: { tone: PillTone; children: ReactNode }) {
  return (
    <span
      className={`inline-block border px-2 py-0.5 text-[13px] font-medium uppercase tracking-wide ${PILL_TONES[tone]}`}
    >
      {children}
    </span>
  );
}

/** Maps a status string to a pill tone without inventing a colour per screen. */
export function pillTone(status: string): PillTone {
  switch (status) {
    case "active":
      return "active";
    case "suspended":
      return "pending";
    case "revoked":
      return "revoked";
    default:
      return "neutral";
  }
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="px-3 py-6 text-[15px] text-ink-soft">{children}</p>;
}

/** A labelled fact, in the app’s EntryRow rhythm. */
export function Detail({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-line py-2 last:border-0">
      <dt className="text-[13px] uppercase tracking-wide text-ink-soft">{label}</dt>
      <dd className="text-right text-[15px] break-words">{children}</dd>
    </div>
  );
}

export function Notice({ tone = "neutral", children }: { tone?: "error" | "ok" | "neutral"; children: ReactNode }) {
  const classes =
    tone === "error"
      ? "border-danger bg-danger/5 text-danger"
      : tone === "ok"
        ? "border-success bg-success/5 text-success"
        : "border-line bg-surface-alt text-ink-soft";
  return <p className={`border px-3 py-2 text-[15px] ${classes}`}>{children}</p>;
}
