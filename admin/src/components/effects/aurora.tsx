"use client";

import { useEffect, useRef } from "react";

export default function Aurora({ className }: { className?: string }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    // Capture as definitely-non-null for closure use (TS can't narrow across closures)
    const cv: HTMLCanvasElement = canvas;
    const cx: CanvasRenderingContext2D = ctx;

    let raf = 0;
    let t = 0;
    let lastTime = performance.now();

    const resize = () => {
      cv.width = cv.offsetWidth * devicePixelRatio;
      cv.height = cv.offsetHeight * devicePixelRatio;
    };
    resize();
    const ro = new ResizeObserver(resize);
    ro.observe(cv);

    // Blobs: each drifts slowly in an elliptical path
    const blobs = [
      { r: 14,  g: 56,  b: 205, ox: 0.25, oy: 0.30, rw: 0.14, rh: 0.10, size: 0.70, spd: 0.22, phase: 0.0 },
      { r: 100, g: 70,  b: 255, ox: 0.72, oy: 0.42, rw: 0.10, rh: 0.14, size: 0.58, spd: 0.17, phase: 1.2 },
      { r: 0,   g: 160, b: 180, ox: 0.50, oy: 0.68, rw: 0.16, rh: 0.08, size: 0.62, spd: 0.13, phase: 2.4 },
      { r: 80,  g: 30,  b: 180, ox: 0.30, oy: 0.60, rw: 0.08, rh: 0.12, size: 0.50, spd: 0.19, phase: 3.8 },
      { r: 0,   g: 100, b: 240, ox: 0.75, oy: 0.70, rw: 0.12, rh: 0.09, size: 0.45, spd: 0.11, phase: 5.1 },
    ];

    function draw(now: number) {
      const dt = Math.min((now - lastTime) / 1000, 0.05);
      lastTime = now;
      t += dt;

      const W = cv.width;
      const H = cv.height;
      cx.clearRect(0, 0, W, H);

      for (const blob of blobs) {
        const a = blob.phase + t * blob.spd;
        const bx = W * (blob.ox + Math.cos(a) * blob.rw);
        const by = H * (blob.oy + Math.sin(a * 1.37) * blob.rh);
        const radius = Math.max(W, H) * blob.size;

        const grad = cx.createRadialGradient(bx, by, 0, bx, by, radius);
        grad.addColorStop(0, `rgba(${blob.r},${blob.g},${blob.b},0.28)`);
        grad.addColorStop(0.4, `rgba(${blob.r},${blob.g},${blob.b},0.12)`);
        grad.addColorStop(1, `rgba(${blob.r},${blob.g},${blob.b},0)`);

        cx.fillStyle = grad;
        cx.fillRect(0, 0, W, H);
      }

      raf = requestAnimationFrame(draw);
    }

    raf = requestAnimationFrame(draw);
    return () => { cancelAnimationFrame(raf); ro.disconnect(); };
  }, []);

  return (
    <canvas
      ref={canvasRef}
      className={className}
      style={{ display: "block", width: "100%", height: "100%" }}
    />
  );
}
