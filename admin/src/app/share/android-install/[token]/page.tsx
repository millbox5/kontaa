import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { Cable, CheckCircle2, ShieldCheck, Smartphone, Terminal } from "lucide-react";

import { AndroidRolloutTerminal } from "@/components/rollout/android-rollout-terminal";
import {
  buildAndroidRolloutBashScript,
  buildAndroidRolloutScript,
  rolloutApiOrigin,
} from "@/lib/android-rollout";
import { licenceServerUrl } from "@/lib/env";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Kontaa Android setup",
  description: "Guided USB installation instructions for Kontaa.",
  robots: { index: false, follow: false },
};

export default async function PublicAndroidInstallPage({
  params,
}: {
  params: Promise<{ token: string }>;
}) {
  const { token } = await params;
  if (!/^[A-Za-z0-9_-]{32,64}$/.test(token)) notFound();

  const apiUrl = licenceServerUrl();
  if (!apiUrl) notFound();
  const response = await fetch(
    `${apiUrl}/api/v1/app/android-rollout/${encodeURIComponent(token)}`,
    { cache: "no-store" },
  );
  if (response.status === 404) notFound();
  if (!response.ok) {
    throw new Error(`The rollout service replied ${response.status}.`);
  }
  const apiOrigin = rolloutApiOrigin(apiUrl);
  const scripts = {
    windows: buildAndroidRolloutScript(apiOrigin),
    linux: buildAndroidRolloutBashScript(apiOrigin),
  };
  return <InstallGuide token={token} scripts={scripts} />;
}

function InstallGuide({
  token,
  scripts,
}: {
  token: string;
  scripts: { windows: string; linux: string };
}) {
  const steps = [
    {
      icon: Smartphone,
      title: "Prepare the phone",
      body: "Enable Developer options, turn on USB debugging, connect a data-capable USB cable and unlock the phone.",
    },
    {
      icon: ShieldCheck,
      title: "Authorize this computer",
      body: "Approve the USB debugging prompt only for a computer you trust. Do not select “Always allow” on a shared device.",
    },
    {
      icon: Terminal,
      title: "Open a terminal",
      body: "Use an elevated PowerShell or Windows Terminal on Windows. On Linux, open Terminal and make sure ADB can access your USB phone.",
    },
    {
      icon: Cable,
      title: "Choose your system and run",
      body: "Select Windows or Linux below and copy its one-line installer command. Review the script and release, then type INSTALL to confirm.",
    },
  ];

  return (
    <main className="min-h-screen bg-canvas px-4 py-8 text-ink sm:px-8 sm:py-12">
      <div className="mx-auto max-w-4xl space-y-6">
        <header className="overflow-hidden rounded-[26px] bg-gradient-to-br from-primary/12 via-surface to-success/10 p-6 ring-1 ring-line sm:p-9">
          <div className="inline-flex items-center gap-2 rounded-full bg-surface/80 px-3 py-1.5 text-[11px] font-bold uppercase tracking-[0.12em] text-primary">
            <Smartphone size={15} />
            Kontaa phone setup
          </div>
          <h1 className="mt-4 max-w-2xl font-display text-[32px] font-bold leading-tight sm:text-[42px]">
            A safer, simpler Android rollout.
          </h1>
          <p className="mt-3 max-w-2xl text-[14px] leading-relaxed text-ink-soft sm:text-[16px]">
            Follow these steps to install the latest Kontaa release over USB.
            The installer verifies the release and updates the app in place,
            preserving local data.
          </p>
          <div className="mt-5 flex flex-wrap gap-2">
            <Badge>Checksum verified</Badge>
            <Badge>Existing data preserved</Badge>
            <Badge>USB installation</Badge>
          </div>
        </header>

        <section aria-label="Installation steps" className="grid gap-3 sm:grid-cols-2">
          {steps.map((step, index) => {
            const Icon = step.icon;
            return (
              <article
                key={step.title}
                className="rounded-2xl bg-surface p-5 shadow-card ring-1 ring-card-bd"
              >
                <div className="flex items-start gap-3">
                  <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary">
                    <Icon size={19} />
                  </span>
                  <div>
                    <p className="text-[11px] font-bold tracking-wide text-primary">
                      STEP {String(index + 1).padStart(2, "0")}
                    </p>
                    <h2 className="mt-1 text-[15px] font-bold">{step.title}</h2>
                    <p className="mt-2 text-[13px] leading-relaxed text-ink-soft">{step.body}</p>
                  </div>
                </div>
              </article>
            );
          })}
        </section>

        <AndroidRolloutTerminal token={token} scripts={scripts} />

        <aside className="rounded-2xl border border-line bg-surface p-5">
          <h2 className="text-[14px] font-bold">What the installer does</h2>
          <ul className="mt-2 list-inside list-disc space-y-1.5 text-[13px] leading-relaxed text-ink-soft">
            <li>Downloads official Google Platform-Tools once and reuses the local copy.</li>
            <li>Downloads the latest Kontaa APK, verifies its SHA-256, and caches it for later installs.</li>
            <li>Shows authorized USB phones and requires you to type INSTALL before changing the selected phone.</li>
            <li>If Kontaa is installed, requires a fresh encrypted school-data backup in the phone&apos;s Downloads folder, then copies that backup and the existing APK(s) to the computer before uninstalling.</li>
            <li>After installing, copies the backup back to Downloads so you can restore it from Settings → School data backup. Sign-in, licence, and device identity are not included.</li>
          </ul>
          <p className="mt-3 text-[12px] leading-relaxed text-ink-faint">
            Review the full script in the terminal panel before running it. Linux USB access may require your distribution&apos;s Android udev rules or membership in its <code>plugdev</code> group; sign out and back in after changing group membership.
          </p>
        </aside>

        <aside className="rounded-2xl border border-success/20 bg-success/8 p-5">
          <div className="flex items-start gap-3">
            <CheckCircle2 size={20} className="mt-0.5 shrink-0 text-success" />
            <div>
              <h2 className="text-[14px] font-bold">When the install finishes</h2>
              <p className="mt-1 text-[13px] leading-relaxed text-ink-soft">
                Turn off USB debugging on the phone. If Developer options were
                enabled only for this install, turn them off too. Android
                requires the phone user to change these settings manually.
                Never unplug while installation is in progress.
              </p>
            </div>
          </div>
        </aside>
        <footer className="pb-4 text-center text-[12px] text-ink-faint">
          Kontaa school management · Shared securely by your school administrator
        </footer>
      </div>
    </main>
  );
}

function Badge({ children }: { children: React.ReactNode }) {
  return (
    <span className="rounded-full bg-surface/85 px-3 py-1.5 text-[11px] font-semibold text-ink-soft ring-1 ring-line/70">
      {children}
    </span>
  );
}
