"use client";

import { useSyncExternalStore } from "react";

import { applyMode, readMode, type ThemeMode } from "./theme";

const MODES: { value: ThemeMode; label: string }[] = [
  { value: "app", label: "Soma" },
  { value: "light", label: "Light" },
  { value: "dim", label: "Dim" },
  { value: "dark", label: "Dark" },
  { value: "system", label: "System" },
];

function subscribe(onChange: () => void) {
  window.addEventListener("kontaa-theme", onChange);
  window.addEventListener("storage", onChange);
  return () => {
    window.removeEventListener("kontaa-theme", onChange);
    window.removeEventListener("storage", onChange);
  };
}

/** Light / Dim / Dark / System, as a segmented control in the top bar. */
export function ThemeToggle() {
  const mode = useSyncExternalStore(subscribe, readMode, () => "dark" as ThemeMode);

  return (
    <div
      role="radiogroup"
      aria-label="Theme"
      className="inline-flex items-center gap-0.5 rounded-control bg-control p-0.5"
    >
      {MODES.map((item) => {
        const active = item.value === mode;
        return (
          <button
            key={item.value}
            type="button"
            role="radio"
            aria-checked={active}
            onClick={() => applyMode(item.value)}
            className={`rounded-[6px] px-2.5 py-1 text-[12px] font-medium transition-colors ${
              active ? "bg-pill text-ink" : "text-ink-faint hover:text-ink-soft"
            }`}
          >
            {item.label}
          </button>
        );
      })}
    </div>
  );
}
