import { LoginForm } from "@/components/login-form";
import { PanelConfigError, adminEmail } from "@/lib/env";

export const metadata = { title: "Sign in" };

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string; reason?: string }>;
}) {
  const { next, reason } = await searchParams;
  const target = safeTarget(next);

  let email = "";
  let configError = "";
  try {
    email = adminEmail();
  } catch (error) {
    configError =
      error instanceof PanelConfigError ? error.message : "PB_ADMIN_EMAIL is not set.";
  }

  return (
    <main className="canvas-glow flex min-h-screen items-center justify-center p-4">
      <div className="w-full max-w-md rounded-[20px] bg-surface shadow-pop ring-1 ring-card-bd">
        <header className="px-6 pt-7 pb-2">
          <div className="flex items-center gap-3">
            <span
              className="grid size-10 place-items-center rounded-[12px] bg-gradient-to-br from-brand-green to-[#4c8a0e] font-[family-name:var(--font-display)] text-[18px] font-bold text-white"
              aria-hidden
            >
              K
            </span>
            <div>
              <h1 className="text-[22px] font-bold leading-tight">Kontaa control panel</h1>
              <p className="text-[13px] text-ink-soft">
                Licences, plans, payments and releases
              </p>
            </div>
          </div>
        </header>

        {configError ? (
          <div className="p-6">
            <p className="rounded-[12px] bg-danger/10 px-4 py-3 text-[14px] text-danger ring-1 ring-danger/20">
              {configError}
            </p>
          </div>
        ) : (
          <LoginForm
            email={email}
            target={target}
            notice={
              reason === "expired"
                ? "Your previous session stopped working — the PocketBase token it " +
                  "held is no longer accepted. Signing in again fixes it."
                : undefined
            }
          />
        )}
      </div>
    </main>
  );
}

/** Only ever bounce back to a path on this panel, never to another site. */
function safeTarget(value?: string): string {
  if (!value || !value.startsWith("/") || value.startsWith("//")) return "/overview";
  return value;
}
