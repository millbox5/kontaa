import Image from "next/image";

import GridDistortion from "@/components/effects/grid-distortion";
import { LoginForm } from "@/components/login-form";
import { OwnerSetupForm } from "@/components/owner-setup-form";

export const metadata = { title: "Sign in" };

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string; reason?: string }>;
}) {
  const { next, reason } = await searchParams;
  const target = safeTarget(next);

  return (
    <main className="relative flex min-h-screen items-center justify-center overflow-hidden p-4">
      <div className="absolute inset-0 z-0" aria-hidden="true">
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
        />
        <div
          className="pointer-events-none absolute inset-0"
          style={{
            background:
              "linear-gradient(180deg, rgba(0,0,0,0.45) 0%, rgba(0,0,0,0.12) 35%, rgba(0,0,0,0.55) 100%)",
          }}
        />
      </div>
      <div className="relative z-10 w-full max-w-md rounded-[20px] bg-surface-solid shadow-pop ring-1 ring-card-bd">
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
