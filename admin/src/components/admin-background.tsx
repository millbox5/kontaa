"use client";

import GridDistortion from "@/components/effects/grid-distortion";

/**
 * The panel's default page background: the React Bits night landscape under the
 * grid-distortion shader. It drifts on its own, scrambles under the pointer and
 * sends a ripple out from each click, and it is tinted with the active theme's
 * page colour so it stays legible in App, Dim, Dark and Light.
 */
export function AdminBackground() {
  return (
    <div className="admin-background" aria-hidden="true">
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
    </div>
  );
}
