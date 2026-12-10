import Image from "next/image";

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
    <main className="canvas-glow flex min-h-screen items-center justify-center p-4">
      <div className="w-full max-w-md rounded-[20px] bg-surface shadow-pop ring-1 ring-card-bd">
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
