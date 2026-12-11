"use client";

import { useEffect, useRef, type CSSProperties, type ReactNode } from "react";

/**
 * A card with a pixel-grid reveal that follows the pointer, plus a click
 * pulse. The pixels take their colours from the active theme variables unless
 * `colors` is supplied, so the effect survives Dim, Dark and Light.
 */

type Origin = "center" | "top-left" | "top-right" | "bottom-left" | "bottom-right";

export interface PixelCardProps {
  children: ReactNode;
  className?: string;
  style?: CSSProperties;
  colors?: string[];
  glowColor?: string;
  shape?: "square" | "round";
  origin?: Origin;
  gap?: number;
  pixelSize?: number;
  speed?: number;
  revealDuration?: number;
  spotlight?: number;
  glow?: number;
  opacity?: number;
  fade?: number;
  trigger?: "hover" | "click";
  radius?: number;
  clickPulse?: boolean;
  intro?: boolean;
  /** Keep the reveal lit by default instead of only while hovered. */
  persistent?: boolean;
  theme?: "dark" | "light";
}

interface Pixel {
  x: number;
  y: number;
  size: number;
  color: string;
  base: number;
  delay: number;
  alpha: number;
}

interface EngineOptions {
  colors?: string[];
  glowColor?: string;
  shape: "square" | "round";
  origin: Origin;
  gap: number;
  pixelSize: number;
  speed: number;
  revealDuration: number;
  spotlight: number;
  glow: number;
  opacity: number;
  fade: number;
  trigger: "hover" | "click";
  clickPulse: boolean;
  intro: boolean;
  persistent: boolean;
  theme: "dark" | "light";
}

function palette(host: HTMLElement, options: EngineOptions): { colors: string[]; glow: string } {
  if (options.colors?.length) {
    return { colors: options.colors, glow: options.glowColor || options.colors[0] };
  }
  const styles = getComputedStyle(host);
  const value = (name: string, fallback: string) =>
    styles.getPropertyValue(name).trim() || fallback;
  const light = options.theme === "light";
  const accent = value("--th-accent", light ? "#a3e635" : "#c5f74f");
  const ink = value("--th-text-strong", light ? "#111111" : "#ededed");
  const faint = value("--th-text-faint", light ? "#8d8d8d" : "#6b6b6b");
  return {
    colors: [accent, faint, ink],
    glow: options.glowColor || accent,
  };
}

function originPoint(origin: Origin, width: number, height: number): { x: number; y: number } {
  switch (origin) {
    case "top-left":
      return { x: 0, y: 0 };
    case "top-right":
      return { x: width, y: 0 };
    case "bottom-left":
      return { x: 0, y: height };
    case "bottom-right":
      return { x: width, y: height };
    default:
      return { x: width / 2, y: height / 2 };
  }
}

class PixelEngine {
  private readonly canvas: HTMLCanvasElement;
  private readonly host: HTMLElement;
  private readonly context: CanvasRenderingContext2D;
  private readonly options: EngineOptions;
  private readonly resizeObserver: ResizeObserver;
  private readonly themeObserver: MutationObserver;
  private pixels: Pixel[] = [];
  private width = 0;
  private height = 0;
  private frame = 0;
  private last = 0;
  private reveal = 0;
  private revealed = false;
  private pointer = { x: -1, y: -1, active: false };
  private glowColor = "#c5f74f";
  private pulseStart = -Infinity;
  private pulseX = 0;
  private pulseY = 0;
  private introTimer: ReturnType<typeof setTimeout> | null = null;
  private destroyed = false;

  constructor(host: HTMLElement, canvas: HTMLCanvasElement, options: EngineOptions) {
    this.host = host;
    this.canvas = canvas;
    const context = canvas.getContext("2d");
    if (!context) throw new Error("PixelCard needs a 2D canvas context.");
    this.context = context;
    this.options = options;

    this.resizeObserver = new ResizeObserver(() => this.resize());
    this.resizeObserver.observe(host);
    this.themeObserver = new MutationObserver(() => this.repaint());
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme", "style", "class"],
    });

    host.addEventListener("pointerenter", this.enter);
    host.addEventListener("pointermove", this.move);
    host.addEventListener("pointerleave", this.leave);
    host.addEventListener("pointerdown", this.down);
    window.addEventListener("kontaa-theme", this.repaint);

    this.resize();
    this.last = performance.now();
    this.frame = requestAnimationFrame(this.tick);

    if (options.intro || options.persistent) {
      this.revealed = true;
      this.introTimer = setTimeout(() => {
        if (!options.persistent && !this.pointer.active) this.revealed = false;
      }, options.revealDuration + 350);
    }
  }

  destroy() {
    this.destroyed = true;
    cancelAnimationFrame(this.frame);
    if (this.introTimer) clearTimeout(this.introTimer);
    this.resizeObserver.disconnect();
    this.themeObserver.disconnect();
    this.host.removeEventListener("pointerenter", this.enter);
    this.host.removeEventListener("pointermove", this.move);
    this.host.removeEventListener("pointerleave", this.leave);
    this.host.removeEventListener("pointerdown", this.down);
    window.removeEventListener("kontaa-theme", this.repaint);
  }

  private resize() {
    const rect = this.host.getBoundingClientRect();
    const width = Math.max(1, Math.floor(rect.width));
    const height = Math.max(1, Math.floor(rect.height));
    if (width === this.width && height === this.height) return;
    this.width = width;
    this.height = height;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    this.canvas.width = Math.round(width * dpr);
    this.canvas.height = Math.round(height * dpr);
    this.canvas.style.width = `${width}px`;
    this.canvas.style.height = `${height}px`;
    this.context.setTransform(dpr, 0, 0, dpr, 0, 0);
    this.repaint();
  }

  private repaint() {
    if (!this.width || !this.height) return;
    const { colors, glow } = palette(this.host, this.options);
    this.glowColor = glow;
    this.host.style.setProperty("--pixel-glow", glow);
    const step = Math.max(2, this.options.pixelSize + this.options.gap);
    const origin = originPoint(this.options.origin, this.width, this.height);
    const maxDistance = Math.hypot(
      Math.max(origin.x, this.width - origin.x),
      Math.max(origin.y, this.height - origin.y),
    );
    const pixels: Pixel[] = [];
    for (let y = 0; y < this.height; y += step) {
      for (let x = 0; x < this.width; x += step) {
        const distance = Math.hypot(x - origin.x, y - origin.y);
        pixels.push({
          x,
          y,
          size: this.options.pixelSize,
          color: colors[Math.floor(Math.random() * colors.length)],
          base: 0.18 + Math.random() * 0.42,
          delay: maxDistance ? (distance / maxDistance) * 0.55 : 0,
          alpha: 0,
        });
      }
    }
    this.pixels = pixels;
  }

  private enter = () => {
    this.pointer.active = true;
    if (this.options.trigger === "hover") this.revealed = true;
  };

  private move = (event: PointerEvent) => {
    const rect = this.host.getBoundingClientRect();
    this.pointer.x = event.clientX - rect.left;
    this.pointer.y = event.clientY - rect.top;
    this.pointer.active = true;
  };

  private leave = () => {
    this.pointer.active = false;
    this.revealed = false;
  };

  private down = (event: PointerEvent) => {
    const rect = this.host.getBoundingClientRect();
    this.pulseX = event.clientX - rect.left;
    this.pulseY = event.clientY - rect.top;
    this.pulseStart = performance.now();
    if (this.options.trigger === "click") this.revealed = true;
  };

  private tick = (now: number) => {
    if (this.destroyed) return;
    const dt = Math.min(34, Math.max(1, now - this.last));
    this.last = now;

    const target = this.options.persistent ? 1 : this.revealed ? 1 : 0;
    const duration = this.revealed
      ? this.options.revealDuration
      : this.options.revealDuration * this.options.fade;
    this.reveal += (target - this.reveal) * (1 - Math.exp(-dt / Math.max(24, duration / 4)));
    if (Math.abs(this.reveal - target) < 0.002) this.reveal = target;

    const pulseAge = now - this.pulseStart;
    const pulse =
      this.options.clickPulse && pulseAge >= 0 && pulseAge < 700
        ? 1 - pulseAge / 700
        : 0;
    const speed = 1 - Math.exp((-dt * this.options.speed) / 1000);
    const radius = Math.max(120, Math.min(420, Math.max(this.width, this.height) * 0.55));
    const { context } = this;

    context.clearRect(0, 0, this.width, this.height);

    if (this.pointer.active && this.reveal > 0.01) {
      const gradient = context.createRadialGradient(
        this.pointer.x,
        this.pointer.y,
        0,
        this.pointer.x,
        this.pointer.y,
        radius,
      );
      gradient.addColorStop(0, this.glowColor);
      gradient.addColorStop(1, "rgba(0, 0, 0, 0)");
      context.save();
      context.globalAlpha = Math.min(0.4, 0.32 * this.options.glow) * this.reveal;
      context.fillStyle = gradient;
      context.fillRect(0, 0, this.width, this.height);
      context.restore();
    }

    if (pulse > 0.01) {
      const gradient = context.createRadialGradient(
        this.pulseX,
        this.pulseY,
        0,
        this.pulseX,
        this.pulseY,
        radius,
      );
      gradient.addColorStop(0, this.glowColor);
      gradient.addColorStop(1, "rgba(0, 0, 0, 0)");
      context.save();
      context.globalAlpha = Math.min(0.5, 0.42 * this.options.glow) * pulse;
      context.fillStyle = gradient;
      context.fillRect(0, 0, this.width, this.height);
      context.restore();
    }

    for (const pixel of this.pixels) {
      const local = Math.max(
        0,
        Math.min(1, (this.reveal - pixel.delay) / Math.max(0.001, 1 - pixel.delay)),
      );
      const dx = pixel.x - this.pointer.x;
      const dy = pixel.y - this.pointer.y;
      const spot = this.pointer.active
        ? Math.max(0, 1 - Math.hypot(dx, dy) / radius) * this.options.spotlight
        : 0;
      const pulseDx = pixel.x - this.pulseX;
      const pulseDy = pixel.y - this.pulseY;
      const burst = pulse
        ? Math.max(0, 1 - Math.hypot(pulseDx, pulseDy) / radius) * pulse * this.options.glow
        : 0;
      const wanted = pixel.base * local * this.options.opacity + spot + burst;
      pixel.alpha += (wanted - pixel.alpha) * speed;
      if (pixel.alpha <= 0.004) continue;

      context.globalAlpha = Math.min(1, pixel.alpha);
      context.fillStyle = pixel.color;
      if (this.options.shape === "round") {
        context.beginPath();
        context.arc(
          pixel.x + pixel.size / 2,
          pixel.y + pixel.size / 2,
          pixel.size / 2,
          0,
          Math.PI * 2,
        );
        context.fill();
      } else {
        context.fillRect(pixel.x, pixel.y, pixel.size, pixel.size);
      }
    }
    context.globalAlpha = 1;
    this.frame = requestAnimationFrame(this.tick);
  };
}

export function PixelCard({
  children,
  className = "",
  style,
  colors,
  glowColor,
  shape = "square",
  origin = "center",
  gap = 5,
  pixelSize = 2,
  speed = 35,
  revealDuration = 600,
  spotlight = 0.5,
  glow = 0.5,
  opacity = 0.35,
  fade = 0.7,
  trigger = "hover",
  radius = 24,
  clickPulse = true,
  intro = true,
  persistent = false,
  theme = "dark",
}: PixelCardProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const host = hostRef.current;
    const canvas = canvasRef.current;
    if (!host || !canvas) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;

    const engine = new PixelEngine(host, canvas, {
      colors,
      glowColor,
      shape,
      origin,
      gap,
      pixelSize,
      speed,
      revealDuration,
      spotlight,
      glow,
      opacity,
      fade,
      trigger,
      clickPulse,
      intro,
      persistent,
      theme,
    });
    return () => engine.destroy();
  }, [
    colors,
    glowColor,
    shape,
    origin,
    gap,
    pixelSize,
    speed,
    revealDuration,
    spotlight,
    glow,
    opacity,
    fade,
    trigger,
    clickPulse,
    intro,
    persistent,
    theme,
  ]);

  return (
    <div
      ref={hostRef}
      className={`relative isolate overflow-hidden ${className}`}
      style={{ borderRadius: radius, ...style }}
    >
      <canvas
        ref={canvasRef}
        aria-hidden
        className="pointer-events-none absolute inset-0 z-0 h-full w-full"
      />
      <div className="relative z-10 h-full">{children}</div>
    </div>
  );
}
