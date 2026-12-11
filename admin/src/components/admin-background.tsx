"use client";

import { useSyncExternalStore } from "react";

import Aurora from "@/components/effects/aurora";
import GridDistortion from "@/components/effects/grid-distortion";
import Topography from "@/components/effects/topography";
import { readBackground, type BackgroundTheme } from "./theme";

function subscribe(cb: () => void) {
  window.addEventListener("kontaa-bg", cb);
  window.addEventListener("storage", cb);
  return () => {
    window.removeEventListener("kontaa-bg", cb);
    window.removeEventListener("storage", cb);
  };
}

const SSR_DEFAULT: BackgroundTheme = "grid";

export function AdminBackground() {
  const bg = useSyncExternalStore(subscribe, readBackground, () => SSR_DEFAULT);

  if (bg === "none") return null;

  return (
    <div className="admin-background" aria-hidden="true">
      {bg === "grid" && (
        <GridDistortion
          imageSrc="/assets/demo/night-landscape.webp"
          grid={15}
          radius={0.18}
          strength={0.15}
          relaxation={0.96}
          mode="drag"
          softness={0}
          chroma={0}
          idle={0.3}
          clickRipple
          intro
          className="admin-background__grid"
        />
      )}
      {bg === "topography" && (
        <Topography
          color="#84cc16"
          lineCount={18}
          lineWidth={3}
          elevation={0}
          foreground={0.65}
          tilt={32}
          speed={0.25}
          direction="forward"
          glow={0.45}
          depthOfField={0.4}
          fog={0.35}
          hoverEffect="lift"
          clickEffect="pulse"
          scale={0.85}
          morph={0.52}
          className="admin-background__grid"
        />
      )}
      {bg === "aurora" && (
        <Aurora className="admin-background__grid" />
      )}
    </div>
  );
}
