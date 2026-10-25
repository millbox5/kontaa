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
    <main className="flex min-h-screen items-center justify-center p-4">
      <div className="w-full max-w-md border border-line bg-surface">
        <header className="border-b border-line px-6 py-5">
          <div className="flex items-center gap-3">
            <span className="inline-block size-8 bg-brand-green" aria-hidden />
            <div>
              <h1 className="text-[22px] font-bold leading-tight">Kontaa admin</h1>
              <p className="text-[13px] text-ink-soft">
                Licences, accounts and backups
              </p>
            </div>
          </div>
        </header>

        {configError ? (
          <div className="p-6">
            <p className="border border-danger bg-danger/5 px-3 py-2 text-[15px] text-danger">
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
  if (!value || !value.startsWith("/") || value.startsWith("//")) return "/licences";
  return value;
}
