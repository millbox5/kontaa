"use client";

import { useEffect, useRef } from "react";

export interface TopographyProps {
  color?: string;
  lineCount?: number;
  lineWidth?: number;
  elevation?: number;
  foreground?: number;
  tilt?: number;
  speed?: number;
  direction?: "forward" | "backward";
  glow?: number;
  depthOfField?: number;
  fog?: number;
  hoverEffect?: "lift" | "none";
  clickEffect?: "pulse" | "none";
  scale?: number;
  morph?: number;
  className?: string;
}

export default function Topography({
  color = "#84cc16",
  lineCount = 18,
  lineWidth = 3,
  elevation = 0,
  foreground = 0.65,
  tilt = 32,
  speed = 0.25,
  direction = "forward",
  glow = 0.45,
  depthOfField = 0.4,
  fog = 0.35,
  hoverEffect = "lift",
  clickEffect = "pulse",
  scale = 0.85,
  morph = 0.52,
  className,
}: TopographyProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const stateRef = useRef({
    mouse: { x: -10000, y: -10000 },
    pulses: [] as Array<{ x: number; y: number; t: number }>,
    t: 0,
  });

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    // Capture as definitely-non-null for closure use (TS can't narrow across closures)
    const cv: HTMLCanvasElement = canvas;
    const cx: CanvasRenderingContext2D = ctx;

    let raf = 0;
    let lastTime = performance.now();

    const resize = () => {
      cv.width = cv.offsetWidth * devicePixelRatio;
      cv.height = cv.offsetHeight * devicePixelRatio;
    };
    resize();
    const ro = new ResizeObserver(resize);
    ro.observe(cv);

    // Resolve the color string to r,g,b
    let colorR = 132, colorG = 204, colorB = 22;
    try {
      const tmp = document.createElement("canvas");
      tmp.width = tmp.height = 1;
      const c = tmp.getContext("2d")!;
      c.fillStyle = color;
      c.fillRect(0, 0, 1, 1);
      const [r, g, b] = c.getImageData(0, 0, 1, 1).data;
      colorR = r; colorG = g; colorB = b;
    } catch {}

    const onMouseMove = (e: MouseEvent) => {
      const rect = cv.getBoundingClientRect();
      stateRef.current.mouse = {
        x: (e.clientX - rect.left) * devicePixelRatio,
        y: (e.clientY - rect.top) * devicePixelRatio,
      };
    };
    const onMouseLeave = () => {
      stateRef.current.mouse = { x: -10000, y: -10000 };
    };
    const onClick = (e: MouseEvent) => {
      if (clickEffect === "none") return;
      const rect = cv.getBoundingClientRect();
      stateRef.current.pulses.push({
        x: (e.clientX - rect.left) * devicePixelRatio,
        y: (e.clientY - rect.top) * devicePixelRatio,
        t: 0,
      });
    };

    if (hoverEffect !== "none") cv.addEventListener("mousemove", onMouseMove);
    cv.addEventListener("mouseleave", onMouseLeave);
    cv.addEventListener("click", onClick);

    function draw(now: number) {
      const dt = Math.min((now - lastTime) / 1000, 0.05);
      lastTime = now;
      const state = stateRef.current;
      const dir = direction === "forward" ? 1 : -1;
      state.t += dt * speed * dir;

      state.pulses = state.pulses
        .map((p) => ({ ...p, t: p.t + dt }))
        .filter((p) => p.t < 2.5);

      const W = cv.width;
      const H = cv.height;
      cx.clearRect(0, 0, W, H);

      cx.save();
      cx.translate(W / 2, H / 2);
      const rad = (tilt * Math.PI) / 180;
      cx.rotate(rad);

      // Un-rotate mouse into drawing space
      const cosA = Math.cos(-rad), sinA = Math.sin(-rad);
      const mdx = state.mouse.x - W / 2;
      const mdy = state.mouse.y - H / 2;
      const mxR = mdx * cosA - mdy * sinA;
      const myR = mdx * sinA + mdy * cosA;

      // Un-rotate each pulse origin too
      const pulsesR = state.pulses.map((p) => {
        const px = p.x - W / 2, py = p.y - H / 2;
        return {
          x: px * cosA - py * sinA,
          y: px * sinA + py * cosA,
          t: p.t,
        };
      });

      const diagLen = Math.sqrt(W * W + H * H);
      const extW = diagLen * 1.1 * scale;
      const extH = diagLen * 1.1;
      const spacing = extH / (lineCount + 1);

      for (let i = 0; i < lineCount; i++) {
        const depth = i / Math.max(lineCount - 1, 1);
        const distFromFG = Math.abs(depth - foreground);
        const fogFactor = Math.max(0, 1 - fog * distFromFG * 2.5);
        const dofFactor = Math.max(0.05, 1 - depthOfField * distFromFG * 2);
        const alpha = Math.max(0.04, fogFactor * 0.9);
        const lw = Math.max(0.5, lineWidth * dofFactor * devicePixelRatio);

        cx.shadowBlur = glow * 30 * dofFactor;
        cx.shadowColor = `rgba(${colorR},${colorG},${colorB},${alpha * 0.5})`;
        cx.lineWidth = lw;
        cx.strokeStyle = `rgba(${colorR},${colorG},${colorB},${alpha})`;

        const baseY = -extH / 2 + (i + 1) * spacing + elevation * spacing;
        const steps = 100;
        const dx = extW / steps;

        cx.beginPath();
        for (let s = 0; s <= steps; s++) {
          const wx = -extW / 2 + s * dx;
          const nx = s / steps;
          const phase = state.t * Math.PI * 2;
          const morphPhase = state.t * morph * Math.PI * 0.5;

          let dy =
            Math.sin(nx * Math.PI * 3 + phase + i * 0.4) * spacing * 0.42 +
            Math.sin(nx * Math.PI * 7 + phase * 1.3 + i * 0.73 + morphPhase) * spacing * 0.21 +
            Math.sin(nx * Math.PI * 13 + phase * 0.7 + i * 1.1 + morphPhase * 0.6) * spacing * 0.1;

          if (hoverEffect === "lift") {
            const distX = wx - mxR;
            const distY = baseY + dy - myR;
            const dist = Math.sqrt(distX * distX + distY * distY);
            const liftRadius = Math.max(W, H) * 0.14;
            if (dist < liftRadius && dist > 0) {
              const str = (1 - dist / liftRadius) ** 2;
              dy += ((baseY + dy - myR) / dist) * str * spacing * 0.9;
            }
          }

          for (const p of pulsesR) {
            const distX = wx - p.x;
            const distY = baseY + dy - p.y;
            const dist = Math.sqrt(distX * distX + distY * distY);
            const wavefront = p.t * Math.max(W, H) * 0.45;
            const bandwidth = Math.max(W, H) * 0.07;
            const waveDist = Math.abs(dist - wavefront);
            if (waveDist < bandwidth) {
              const str = (1 - waveDist / bandwidth) * Math.exp(-p.t * 1.5);
              dy += Math.sin(p.t * 12) * str * spacing * 1.2;
            }
          }

          if (s === 0) cx.moveTo(wx, baseY + dy);
          else cx.lineTo(wx, baseY + dy);
        }
        cx.stroke();
      }

      cx.restore();
      raf = requestAnimationFrame(draw);
    }

    raf = requestAnimationFrame(draw);
    return () => {
      cancelAnimationFrame(raf);
      ro.disconnect();
      cv.removeEventListener("mousemove", onMouseMove);
      cv.removeEventListener("mouseleave", onMouseLeave);
      cv.removeEventListener("click", onClick);
    };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [color, lineCount, lineWidth, elevation, foreground, tilt, speed, direction, glow, depthOfField, fog, hoverEffect, clickEffect, scale, morph]);

  return (
    <canvas
      ref={canvasRef}
      className={className}
      style={{ display: "block", width: "100%", height: "100%" }}
    />
  );
}
