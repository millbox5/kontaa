"use client";

import GridDistortion from "@/components/effects/grid-distortion";

/**
 * The panel's default page background: a slow-drifting night landscape under
 * the grid-distortion shader. It never reads the pointer — the only motion is
 * the gentle idle drift — and it is tinted with the active theme's page colour
 * so it stays legible in App, Dim, Dark and Light.
 */
export function AdminBackground() {
  return (
    <div className="admin-background" aria-hidden="true">
      <GridDistortion
        imageSrc="/brand/admin-background.webp"
        grid={18}
        radius={0.2}
        strength={0.12}
        relaxation={0.95}
        mode="drag"
        softness={0.35}
        chroma={0}
        idle={0.18}
        clickRipple={false}
        intro={false}
        interactive={false}
        className="admin-background__grid"
      />
    </div>
  );
}
