"use client";

import { useSyncExternalStore } from "react";

import { readBackground, saveBackground, type BackgroundTheme } from "@/components/theme";

function subscribe(cb: () => void) {
  window.addEventListener("kontaa-bg", cb);
  window.addEventListener("storage", cb);
  return () => {
    window.removeEventListener("kontaa-bg", cb);
    window.removeEventListener("storage", cb);
  };
}

const THEMES: {
  value: BackgroundTheme;
  label: string;
  description: string;
  preview: React.ReactNode;
}[] = [
  {
    value: "grid",
    label: "Night grid",
    description: "Distorted landscape with a slow idle drift.",
    preview: <GridPreview />,
  },
  {
    value: "topography",
    label: "Topography",
    description: "Animated contour lines with hover and click effects.",
    preview: <TopoPreview />,
  },
  {
    value: "aurora",
    label: "Aurora",
    description: "Soft drifting glow in blue and violet.",
    preview: <AuroraPreview />,
  },
  {
    value: "none",
    label: "None",
    description: "Plain canvas — no animated background.",
    preview: <NonePreview />,
  },
];

export function BackgroundPicker() {
  const current = useSyncExternalStore(subscribe, readBackground, () => "grid" as BackgroundTheme);

  return (
    <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
      {THEMES.map((theme) => {
        const active = current === theme.value;
        return (
          <button
            key={theme.value}
            type="button"
            onClick={() => saveBackground(theme.value)}
            className={`group relative flex flex-col overflow-hidden rounded-xl text-left ring-1 transition-all duration-150 active:scale-[0.98] ${
              active
                ? "ring-2 ring-brand shadow-[0_0_0_4px_rgba(14,56,205,0.15)]"
                : "ring-line hover:ring-line-strong"
            }`}
            aria-pressed={active}
          >
            <div className="h-24 w-full overflow-hidden bg-canvas">{theme.preview}</div>
            <div className="flex flex-col gap-0.5 bg-surface px-3 py-2.5">
              <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink">
                {theme.label}
                {active && (
                  <span className="ml-auto rounded-full bg-brand px-1.5 py-px text-[10px] font-semibold text-white">
                    Active
                  </span>
                )}
              </span>
              <span className="text-[11.5px] leading-snug text-ink-faint">{theme.description}</span>
            </div>
          </button>
        );
      })}
    </div>
  );
}

// ── Static preview thumbnails ──────────────────────────────────────────────

function GridPreview() {
  return (
    <svg viewBox="0 0 160 96" className="h-full w-full" aria-hidden>
      <rect width="160" height="96" fill="#1a1b1f" />
      {/* Grid lines */}
      {Array.from({ length: 9 }).map((_, i) => (
        <line key={`v${i}`} x1={i * 20} y1={0} x2={i * 20} y2={96} stroke="#ffffff0d" strokeWidth="0.5" />
      ))}
      {Array.from({ length: 6 }).map((_, i) => (
        <line key={`h${i}`} x1={0} y1={i * 20} x2={160} y2={i * 20} stroke="#ffffff0d" strokeWidth="0.5" />
      ))}
      {/* Distortion blobs */}
      <ellipse cx="55" cy="62" rx="40" ry="22" fill="#ffffff07" />
      <ellipse cx="110" cy="38" rx="30" ry="18" fill="#ffffff05" />
      {/* Glow */}
      <circle cx="80" cy="55" r="45" fill="url(#gGrid)" />
      <defs>
        <radialGradient id="gGrid" cx="50%" cy="50%">
          <stop offset="0%" stopColor="#7a96ff" stopOpacity="0.12" />
          <stop offset="100%" stopColor="#7a96ff" stopOpacity="0" />
        </radialGradient>
      </defs>
    </svg>
  );
}

function TopoPreview() {
  // Wavy contour lines at a tilt
  const lines = Array.from({ length: 8 }, (_, i) => {
    const y = 12 + i * 10.5;
    const amp = 3.5 + (i % 3) * 1.5;
    const freq = 0.04 + (i % 2) * 0.02;
    const phase = i * 0.6;
    const pts = Array.from({ length: 33 }, (_, s) => {
      const x = s * 5;
      const dy = Math.sin(x * freq + phase) * amp + Math.sin(x * freq * 2.3 + phase * 1.4) * amp * 0.5;
      return `${x},${y + dy}`;
    }).join(" ");
    const depth = i / 7;
    const alpha = 0.15 + (1 - Math.abs(depth - 0.65) * 2) * 0.75;
    const lw = 0.8 + (1 - Math.abs(depth - 0.65) * 2) * 1.2;
    return { pts, alpha, lw, i };
  });

  return (
    <svg viewBox="0 0 160 96" className="h-full w-full" aria-hidden>
      <rect width="160" height="96" fill="#1a1b1f" />
      <g transform="rotate(-10, 80, 48)">
        {lines.map(({ pts, alpha, lw, i }) => (
          <polyline
            key={i}
            points={pts}
            fill="none"
            stroke={`rgba(132,204,22,${alpha.toFixed(2)})`}
            strokeWidth={lw}
            filter={alpha > 0.5 ? "url(#glowTopo)" : undefined}
          />
        ))}
      </g>
      <defs>
        <filter id="glowTopo" x="-20%" y="-80%" width="140%" height="260%">
          <feGaussianBlur in="SourceGraphic" stdDeviation="1.2" result="blur" />
          <feMerge><feMergeNode in="blur" /><feMergeNode in="SourceGraphic" /></feMerge>
        </filter>
      </defs>
    </svg>
  );
}

function AuroraPreview() {
  return (
    <svg viewBox="0 0 160 96" className="h-full w-full" aria-hidden>
      <rect width="160" height="96" fill="#0d0e14" />
      <circle cx="45" cy="35" r="65" fill="url(#aBlue)" />
      <circle cx="115" cy="55" r="55" fill="url(#aIndigo)" />
      <circle cx="80" cy="72" r="50" fill="url(#aTeal)" />
      <circle cx="30" cy="68" r="40" fill="url(#aPurple)" />
      <defs>
        <radialGradient id="aBlue" cx="50%" cy="50%">
          <stop offset="0%" stopColor="#0e38cd" stopOpacity="0.5" />
          <stop offset="100%" stopColor="#0e38cd" stopOpacity="0" />
        </radialGradient>
        <radialGradient id="aIndigo" cx="50%" cy="50%">
          <stop offset="0%" stopColor="#6446ff" stopOpacity="0.45" />
          <stop offset="100%" stopColor="#6446ff" stopOpacity="0" />
        </radialGradient>
        <radialGradient id="aTeal" cx="50%" cy="50%">
          <stop offset="0%" stopColor="#00a8b4" stopOpacity="0.4" />
          <stop offset="100%" stopColor="#00a8b4" stopOpacity="0" />
        </radialGradient>
        <radialGradient id="aPurple" cx="50%" cy="50%">
          <stop offset="0%" stopColor="#501eb4" stopOpacity="0.4" />
          <stop offset="100%" stopColor="#501eb4" stopOpacity="0" />
        </radialGradient>
      </defs>
    </svg>
  );
}

function NonePreview() {
  return (
    <svg viewBox="0 0 160 96" className="h-full w-full" aria-hidden>
      <rect width="160" height="96" fill="#1e1f23" />
      <text
        x="80"
        y="52"
        textAnchor="middle"
        fill="rgba(255,255,255,0.12)"
        fontSize="11"
        fontFamily="system-ui, sans-serif"
        fontWeight="600"
        letterSpacing="0.1em"
      >
        CLEAN
      </text>
    </svg>
  );
}
