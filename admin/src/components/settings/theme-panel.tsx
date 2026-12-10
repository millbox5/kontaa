"use client";

import { useSyncExternalStore } from "react";
import { Palette, RotateCcw, Sparkles } from "lucide-react";

import { Panel } from "@/components/ui";
import {
  applyDoodle,
  applyMode,
  readDoodle,
  readMode,
  readOverrides,
  saveOverrides,
  setToken,
  stylesheetValue,
  type DoodleTarget,
  type ThemeMode,
} from "@/components/theme";

const MODES: { value: ThemeMode; label: string }[] = [
  { value: "dark", label: "Dark" },
  { value: "dim", label: "Dim" },
  { value: "app", label: "App" },
  { value: "light", label: "Light" },
  { value: "system", label: "System" },
];

const DOODLES: { value: DoodleTarget; label: string }[] = [
  { value: "none", label: "Off" },
  { value: "background", label: "Background" },
  { value: "sidebar", label: "Sidebar" },
  { value: "both", label: "Both" },
];

const COLOURS: { token: string; label: string }[] = [
  { token: "--th-bg-page", label: "Page background" },
  { token: "--th-card-bg", label: "Card background" },
  { token: "--th-card-bd", label: "Card border" },
  { token: "--th-text-strong", label: "Heading text" },
  { token: "--th-text-muted", label: "Body text" },
  { token: "--th-accent", label: "Accent" },
  { token: "--th-brand-fill", label: "Buttons" },
  { token: "--th-side", label: "Sidebar" },
  { token: "--th-side-ink", label: "Sidebar text" },
];

const EMPTY: Record<string, string> = {};

// Cached snapshots keep useSyncExternalStore stable between renders; every
// kontaa-theme / storage event clears them and re-reads localStorage.
let overridesCache: Record<string, string> | null = null;
let doodleCache: DoodleTarget | null = null;
const noopSubscribe = () => () => {};

function subscribe(onChange: () => void) {
  const handler = () => {
    overridesCache = null;
    doodleCache = null;
    onChange();
  };
  window.addEventListener("kontaa-theme", handler);
  window.addEventListener("storage", handler);
  return () => {
    window.removeEventListener("kontaa-theme", handler);
    window.removeEventListener("storage", handler);
  };
}

function overridesSnapshot(): Record<string, string> {
  if (overridesCache === null) overridesCache = readOverrides();
  return overridesCache;
}

function doodleSnapshot(): DoodleTarget {
  if (doodleCache === null) doodleCache = readDoodle();
  return doodleCache;
}

/** A colour the browser accepts in `<input type="color">`. */
function toHex(value: string): string {
  const trimmed = value.trim();
  if (/^#[0-9a-f]{6}$/i.test(trimmed)) return trimmed.toLowerCase();
  if (/^#[0-9a-f]{3}$/i.test(trimmed)) {
    return `#${trimmed[1]}${trimmed[1]}${trimmed[2]}${trimmed[2]}${trimmed[3]}${trimmed[3]}`.toLowerCase();
  }
  const match = trimmed.match(/rgba?\(([^)]+)\)/i);
  if (match) {
    const [r, g, b] = match[1].split(",").slice(0, 3).map((part) => Math.round(Number(part.trim())));
    if ([r, g, b].every((n) => Number.isFinite(n))) {
      return `#${[r, g, b]
        .map((n) => Math.max(0, Math.min(255, n)).toString(16).padStart(2, "0"))
        .join("")}`;
    }
  }
  return "#000000";
}

export function ThemePanel() {
  const mounted = useSyncExternalStore(noopSubscribe, () => true, () => false);
  const mode = useSyncExternalStore(subscribe, readMode, () => "dark" as ThemeMode);
  const overrides = useSyncExternalStore(subscribe, overridesSnapshot, () => EMPTY);
  const doodle = useSyncExternalStore(subscribe, doodleSnapshot, () => "none" as DoodleTarget);

  // Read the theme's own value for each token, ignoring the inline overrides.
  const effective: Record<string, string> = {};
  if (mounted) {
    for (const field of COLOURS) effective[field.token] = stylesheetValue(field.token);
  }

  function setColour(token: string, value: string) {
    const next = { ...overrides, [token]: value };
    setToken(token, value);
    saveOverrides(next);
    window.dispatchEvent(new Event("kontaa-theme"));
  }

  function resetColours() {
    for (const field of COLOURS) setToken(field.token, null);
    saveOverrides({});
    window.dispatchEvent(new Event("kontaa-theme"));
  }

  function chooseDoodle(target: DoodleTarget) {
    applyDoodle(target);
  }

  return (
    <Panel
      title="Appearance"
      description="Set the theme, colours and doodles once. The choice is saved in this browser and applied to every page until you change it."
    >
      <div className="space-y-6">
        <section>
          <h3 className="text-[12px] font-semibold uppercase tracking-[0.1em] text-ink-faint">
            Theme
          </h3>
          <div
            role="radiogroup"
            aria-label="Theme mode"
            className="mt-2 flex flex-wrap gap-1.5 rounded-[10px] bg-surface-alt p-1 ring-1 ring-line/70"
          >
            {MODES.map((item) => (
              <button
                key={item.value}
                type="button"
                role="radio"
                aria-checked={mode === item.value}
                onClick={() => applyMode(item.value)}
                className={`flex-1 rounded-[7px] px-3 py-1.5 text-[12.5px] font-medium transition ${
                  mode === item.value
                    ? "bg-surface text-ink shadow-sm ring-1 ring-line"
                    : "text-ink-faint hover:text-ink-soft"
                }`}
              >
                {item.label}
              </button>
            ))}
          </div>
        </section>

        <section>
          <div className="flex items-center justify-between gap-3">
            <h3 className="flex items-center gap-2 text-[12px] font-semibold uppercase tracking-[0.1em] text-ink-faint">
              <Palette size={14} />
              Colours
            </h3>
            <button
              type="button"
              onClick={resetColours}
              className="inline-flex items-center gap-1.5 text-[12px] font-medium text-ink-soft transition hover:text-ink"
            >
              <RotateCcw size={13} />
              Reset colours
            </button>
          </div>
          <div className="mt-2 grid gap-2 sm:grid-cols-2 xl:grid-cols-3">
            {COLOURS.map((field) => {
              const value = overrides[field.token] ?? effective[field.token] ?? "#000000";
              return (
                <label
                  key={field.token}
                  className="flex items-center gap-3 rounded-[10px] bg-surface-alt/60 p-2.5 ring-1 ring-line/70"
                >
                  <input
                    type="color"
                    value={toHex(value)}
                    onChange={(event) => setColour(field.token, event.target.value)}
                    aria-label={field.label}
                    className="size-9 shrink-0 cursor-pointer rounded-[7px] border border-line bg-transparent p-0"
                  />
                  <span className="min-w-0">
                    <span className="block truncate text-[12.5px] font-medium text-ink">
                      {field.label}
                    </span>
                    <span className="block font-mono text-[11px] uppercase text-ink-faint">
                      {toHex(value)}
                    </span>
                  </span>
                </label>
              );
            })}
          </div>
        </section>

        <section>
          <h3 className="flex items-center gap-2 text-[12px] font-semibold uppercase tracking-[0.1em] text-ink-faint">
            <Sparkles size={14} />
            Doodles
          </h3>
          <p className="mt-1 text-[12.5px] text-ink-soft">
            Draw the scattered line pattern on the page background, the sidebar, both, or nowhere.
          </p>
          <div
            role="radiogroup"
            aria-label="Doodle placement"
            className="mt-2 inline-flex flex-wrap gap-1.5 rounded-[10px] bg-surface-alt p-1 ring-1 ring-line/70"
          >
            {DOODLES.map((item) => (
              <button
                key={item.value}
                type="button"
                role="radio"
                aria-checked={doodle === item.value}
                onClick={() => chooseDoodle(item.value)}
                className={`rounded-[7px] px-3 py-1.5 text-[12.5px] font-medium transition ${
                  doodle === item.value
                    ? "bg-surface text-ink shadow-sm ring-1 ring-line"
                    : "text-ink-faint hover:text-ink-soft"
                }`}
              >
                {item.label}
              </button>
            ))}
          </div>
        </section>

        <p className="border-t border-line pt-4 text-[12px] text-ink-faint">
          Changes apply instantly across the whole panel. Colours are saved as overrides on top of the
          chosen theme; reset them any time to return to the theme&apos;s own palette.
        </p>
      </div>
    </Panel>
  );
}
