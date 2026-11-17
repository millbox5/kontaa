"use client";

import {
  createContext,
  useContext,
  useRef,
  useState,
  type CSSProperties,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from "react";

/**
 * A bento grid whose cards follow the pointer with a border glow and a
 * spotlight. Colours come from the active theme variables, so Dim, Dark and
 * Light all keep their own palette.
 */

interface BentoOptions {
  radius?: number;
  enableBorderGlow: boolean;
  enableSpotlight: boolean;
  spotlightRadius: number;
  clickEffect: boolean;
}

const DEFAULTS: BentoOptions = {
  radius: undefined,
  enableBorderGlow: true,
  enableSpotlight: true,
  spotlightRadius: 300,
  clickEffect: true,
};

const BentoContext = createContext<BentoOptions>(DEFAULTS);

export interface MagicBentoProps extends Partial<BentoOptions> {
  children: ReactNode;
  className?: string;
  columns?: number;
  rowHeight?: number;
  gap?: number;
}

export function MagicBento({
  children,
  className = "",
  columns = 4,
  rowHeight,
  gap = 12,
  radius,
  enableBorderGlow = true,
  enableSpotlight = true,
  spotlightRadius = 300,
  clickEffect = true,
}: MagicBentoProps) {
  const options: BentoOptions = {
    radius,
    enableBorderGlow,
    enableSpotlight,
    spotlightRadius,
    clickEffect,
  };
  const style = {
    "--bento-columns": columns,
    "--bento-gap": `${gap}px`,
    "--bento-spotlight-radius": `${spotlightRadius}px`,
    ...(rowHeight ? { gridAutoRows: `${rowHeight}px` } : {}),
  } as CSSProperties;

  return (
    <BentoContext.Provider value={options}>
      <div className={`bento-grid ${className}`} style={style}>
        {children}
      </div>
    </BentoContext.Provider>
  );
}

export function BentoCard({
  children,
  className = "",
}: {
  children: ReactNode;
  className?: string;
}) {
  const options = useContext(BentoContext);
  const ref = useRef<HTMLDivElement>(null);
  const nextRipple = useRef(0);
  const [ripples, setRipples] = useState<{ id: number; x: number; y: number }[]>([]);

  function move(event: ReactPointerEvent<HTMLDivElement>) {
    const node = ref.current;
    if (!node) return;
    const rect = node.getBoundingClientRect();
    node.style.setProperty("--bento-card-x", `${event.clientX - rect.left}px`);
    node.style.setProperty("--bento-card-y", `${event.clientY - rect.top}px`);
  }

  function down(event: ReactPointerEvent<HTMLDivElement>) {
    if (!options.clickEffect) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const node = ref.current;
    if (!node) return;
    const rect = node.getBoundingClientRect();
    const id = nextRipple.current++;
    setRipples((current) => [
      ...current,
      { id, x: event.clientX - rect.left, y: event.clientY - rect.top },
    ]);
  }

  const classes = [
    "bento-card",
    options.enableBorderGlow ? "bento-card--glow" : "",
    options.enableSpotlight ? "bento-card--spotlight" : "",
    className,
  ]
    .filter(Boolean)
    .join(" ");

  return (
    <div
      ref={ref}
      className={classes}
      style={options.radius === undefined ? undefined : { borderRadius: options.radius }}
      onPointerMove={move}
      onPointerDown={down}
    >
      {ripples.map((ripple) => (
        <span
          key={ripple.id}
          className="bento-ripple"
          style={{ left: ripple.x, top: ripple.y }}
          onAnimationEnd={() =>
            setRipples((current) => current.filter((item) => item.id !== ripple.id))
          }
        />
      ))}
      <div className="relative z-10 h-full">{children}</div>
    </div>
  );
}
