import Image from "next/image";

import { LoginForm } from "@/components/login-form";
import { OwnerSetupForm } from "@/components/owner-setup-form";
import GradientASCII from "./GradientASCII";

export const metadata = { title: "Sign in" };

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string; reason?: string }>;
}) {
  const { next, reason } = await searchParams;
  const target = safeTarget(next);

  return (
    <main className="canvas-glow relative flex min-h-screen items-center justify-center overflow-hidden p-4">
      <div className="absolute inset-0 z-0" aria-hidden="true">
        <GradientASCII
          colors={["#1e3fd8", "#f6f8ff", "#a5d8ff", "#38bdf8"]}
          shape="horizon"
          characters=" =+xX0S8#@"
          cellSize={18}
          density={0.8}
          glyphOpacity={0.85}
          glow={0.2}
          depthOfField={0}
          flicker={0.2}
          softness={0.5}
          scale={1}
          flow={0.5}
          speed={1}
          gradientOpacity={0.9}
          grain={0.08}
          variation={0}
          mouseInteraction
          scrambleRadius={0.1}
          clickEffect="wave"
          intro
          lightMode={false}
        />
      </div>
      <div className="relative z-10 w-full max-w-md rounded-[20px] bg-surface shadow-pop ring-1 ring-card-bd">
        <header className="px-6 pt-7 pb-2">
          <div className="flex items-center gap-3">
            <Image
              src="/logo.png"
              alt=""
              width={35}
              height={40}
              className="h-10 w-auto"
              aria-hidden
            />
            <div>
              <h1 className="text-[22px] font-bold leading-tight">Kontaa control panel</h1>
              <p className="text-[13px] text-ink-soft">
                Licences, plans, payments and releases
              </p>
            </div>
          </div>
        </header>

        <LoginForm
          target={target}
          notice={
            reason === "expired"
              ? "Your previous Admin session expired. Sign in again."
              : undefined
          }
        />
        <OwnerSetupForm />
      </div>
    </main>
  );
}

/** Only ever bounce back to a path on this panel, never to another site. */
function safeTarget(value?: string): string {
  if (!value || !value.startsWith("/") || value.startsWith("//")) return "/overview";
  return value;
}
