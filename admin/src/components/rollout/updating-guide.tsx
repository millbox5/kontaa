"use client";

import Image from "next/image";
import { useState, useSyncExternalStore } from "react";
import {
  Cable,
  Check,
  CheckCircle2,
  CircleHelp,
  Clock3,
  Copy,
  Info,
  ShieldCheck,
  Terminal,
  Wifi,
} from "lucide-react";

import GridDistortion from "@/components/effects/grid-distortion";

type DeviceKey = "android" | "windows" | "linux";
type InstallKey = "windows" | "linux";

const subscribeToLocation = () => () => {};
const getClientOrigin = () => window.location.origin;
const getServerOrigin = () => "";

interface Step {
  title: string;
  body: string;
}

interface Guide {
  label: string;
  short: string;
  meta: string;
  time: string;
  brand: string;
  brandWidth: number;
  steps: Step[];
  verify: string;
  tip: string;
}

const DEVICES: DeviceKey[] = ["android", "windows", "linux"];

const GUIDES: Record<DeviceKey, Guide> = {
  android: {
    label: "Android phone",
    short: "Phones and tablets",
    meta: "Android 10 or newer",
    time: "About 3 minutes",
    brand: "/brand/android.svg",
    brandWidth: 20,
    steps: [
      {
        title: "Open Kontaa",
        body: "Launch Kontaa from the home screen and stay signed in with the school account.",
      },
      {
        title: "Open the app menu",
        body: "Tap the menu button in the top corner, then open Settings.",
      },
      {
        title: "Check for updates",
        body: "Choose About, then Check for updates. Accept the download when it appears.",
      },
      {
        title: "Install and wait",
        body: "Keep the phone unlocked and connected until the update finishes. Do not close the app while it installs.",
      },
    ],
    verify:
      "Open Settings → About and confirm the version has changed. Your records and sign-in should still be there.",
    tip: "If no update appears, make sure the phone is on the school Wi‑Fi, close Kontaa, reopen it and check again.",
  },
  windows: {
    label: "Windows",
    short: "Windows 10 and 11",
    meta: "Kontaa for Windows",
    time: "About 2 minutes",
    brand: "/brand/windows.svg",
    brandWidth: 18,
    steps: [
      {
        title: "Open Kontaa",
        body: "Start Kontaa from the Start menu or the desktop shortcut.",
      },
      {
        title: "Open Settings",
        body: "Select Settings in the sidebar, then open the Updates section.",
      },
      {
        title: "Check for updates",
        body: "Choose Check for updates and let Kontaa download the new version.",
      },
      {
        title: "Restart if asked",
        body: "If Kontaa asks to restart, save any open work and let it reopen. Keep the computer connected to power.",
      },
    ],
    verify:
      "Open Settings → About and confirm the version has changed. Your records and sign-in should still be there.",
    tip: "If the update stalls, close Kontaa from the system tray, reopen it and choose Check for updates again.",
  },
  linux: {
    label: "Linux",
    short: "Ubuntu, Debian, Fedora",
    meta: "Kontaa for Linux",
    time: "About 2 minutes",
    brand: "/brand/linux.svg",
    brandWidth: 18,
    steps: [
      {
        title: "Open Kontaa",
        body: "Launch Kontaa from your applications menu or the desktop shortcut.",
      },
      {
        title: "Open Settings",
        body: "Open Settings from the sidebar and select the Updates section.",
      },
      {
        title: "Check for updates",
        body: "Choose Check for updates and allow Kontaa to download the new version.",
      },
      {
        title: "Restart if asked",
        body: "If Kontaa asks to restart, save your work and let it reopen. Keep the computer plugged in.",
      },
    ],
    verify:
      "Open Settings → About and confirm the version has changed. Your records and sign-in should still be there.",
    tip: "If the update does not appear, reopen Kontaa from the applications menu and check for updates once more.",
  },
};

const BEFORE = [
  { icon: Wifi, text: "A stable internet connection" },
  { icon: ShieldCheck, text: "Five quiet minutes, uninterrupted" },
  { icon: Clock3, text: "The device charged or plugged in" },
];

export function UpdatingGuide({ token, name = "" }: { token: string; name?: string }) {
  const [active, setActive] = useState<DeviceKey>("android");
  const [installPlatform, setInstallPlatform] = useState<InstallKey>("windows");
  const [copied, setCopied] = useState(false);
  const [copyError, setCopyError] = useState("");
  const [copiedUpdater, setCopiedUpdater] = useState(false);
  const [copyUpdaterError, setCopyUpdaterError] = useState("");
  const origin = useSyncExternalStore(
    subscribeToLocation,
    getClientOrigin,
    getServerOrigin,
  );
  const guide = GUIDES[active];

  const installerUrl = origin
    ? `${origin}/share/android-install/${encodeURIComponent(token)}/installer/${installPlatform}`
    : "";
  const command =
    installPlatform === "windows"
      ? `$script = Join-Path $env:TEMP 'kontaa-install.ps1'\ncurl.exe -fsSL '${installerUrl}' -o $script\nif ($LASTEXITCODE -eq 0) { powershell.exe -ExecutionPolicy Bypass -File $script }`
      : `curl -fsSL '${installerUrl}' | bash`;
  const commandLines = command.split("\n");

  async function copyCommand() {
    if (!origin) return;
    try {
      await navigator.clipboard.writeText(command);
      setCopied(true);
      setCopyError("");
      window.setTimeout(() => setCopied(false), 2200);
    } catch (cause) {
      setCopied(false);
      setCopyError(cause instanceof Error ? cause.message : "Clipboard access failed.");
    }
  }

  const updaterCommand =
    active === "windows"
      ? `$r = Invoke-RestMethod 'https://api.kontaa.kaascan.com/api/v1/app/update?platform=windows'\nInvoke-WebRequest $r.download_url -OutFile "$env:TEMP\\kontaa-update.exe"\nStart-Process "$env:TEMP\\kontaa-update.exe" /S -Wait`
      : `curl -fsSL https://api.kontaa.kaascan.com/api/v1/app/update/linux | sudo bash`;
  const updaterLines = updaterCommand.split("\n");

  async function copyUpdaterCommand() {
    try {
      await navigator.clipboard.writeText(updaterCommand);
      setCopiedUpdater(true);
      setCopyUpdaterError("");
      window.setTimeout(() => setCopiedUpdater(false), 2200);
    } catch (cause) {
      setCopiedUpdater(false);
      setCopyUpdaterError(cause instanceof Error ? cause.message : "Clipboard access failed.");
    }
  }

  return (
    <main className="relative min-h-screen overflow-hidden px-4 py-8 sm:px-8 sm:py-12">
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
              "linear-gradient(180deg, rgba(0,0,0,0.58) 0%, rgba(0,0,0,0.3) 30%, rgba(0,0,0,0.64) 100%)",
          }}
        />
      </div>
      <div className="relative z-10 mx-auto max-w-5xl space-y-6">
        <header className="flex items-center justify-between gap-4">
          <span className="flex items-center gap-2 text-[14px] font-semibold tracking-tight text-white">
            <Image
              src="/logo.png"
              alt=""
              width={26}
              height={29}
              className="h-7 w-auto"
              aria-hidden
            />
            Kontaa
          </span>
          <span className="hidden items-center gap-1.5 rounded-full bg-white/10 px-3 py-1.5 text-[11px] font-medium text-white/75 ring-1 ring-white/15 sm:inline-flex">
            <ShieldCheck size={13} className="text-primary" />
            Shared securely by your school
          </span>
        </header>

        <section className="overflow-hidden rounded-[14px] bg-surface p-6 shadow-card ring-1 ring-card-bd sm:p-9">
          <p className="text-[11px] font-bold uppercase tracking-[0.14em] text-primary">
            School administrator
          </p>
          <h1 className="mt-2 max-w-2xl font-display text-[30px] font-bold leading-tight tracking-tight sm:text-[40px]">
            {name ? `Hello, ${name}.` : "Hello there."}
          </h1>
          <p className="mt-3 max-w-2xl text-[14px] leading-relaxed text-ink-soft sm:text-[16px]">
            Here is a short guide to keep Kontaa up to date on your devices. Pick
            one and follow a few steps — your records stay intact.
          </p>
          <div className="mt-5 flex flex-wrap gap-2">
            <Badge>Updating guide</Badge>
            <Badge>Records preserved</Badge>
            <Badge>Takes a few minutes</Badge>
          </div>
        </section>

        <section aria-label="Choose your device" className="grid gap-3 sm:grid-cols-3">
          {DEVICES.map((key) => {
            const item = GUIDES[key];
            const selected = active === key;
            return (
              <button
                key={key}
                type="button"
                onClick={() => setActive(key)}
                aria-pressed={selected}
                className={`group relative overflow-hidden rounded-[12px] p-4 text-left transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/60 ${
                  selected
                    ? "bg-surface ring-2 ring-primary/60"
                    : "bg-surface ring-1 ring-line hover:ring-line-strong"
                }`}
              >
                <span
                  aria-hidden
                  className="admin-grid pointer-events-none absolute inset-0 transition-opacity duration-300"
                  style={{ opacity: selected ? 0.9 : 0.4 }}
                />
                <div className="relative flex items-start justify-between gap-3">
                  <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-surface-alt ring-1 ring-line">
                    <Image
                      src={item.brand}
                      alt=""
                      width={item.brandWidth}
                      height={item.brandWidth}
                      unoptimized
                      className="opacity-80"
                    />
                  </span>
                  {selected ? (
                    <CheckCircle2 size={18} className="shrink-0 text-primary" />
                  ) : null}
                </div>
                <div className="relative mt-3">
                  <p className="text-[14px] font-semibold text-ink">{item.label}</p>
                  <p className="text-[12px] text-ink-faint">{item.short}</p>
                </div>
              </button>
            );
          })}
        </section>

        <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_300px]">
          <section
            aria-label={`${guide.label} update steps`}
            className="rounded-[12px] bg-surface p-5 shadow-card ring-1 ring-card-bd sm:p-6"
          >
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-line pb-4">
              <div className="flex items-center gap-3">
                <span className="grid size-10 place-items-center rounded-lg bg-surface-alt ring-1 ring-line">
                  <Image
                    src={guide.brand}
                    alt=""
                    width={guide.brandWidth}
                    height={guide.brandWidth}
                    unoptimized
                  />
                </span>
                <div>
                  <h2 className="text-[15px] font-bold text-ink">{guide.label}</h2>
                  <p className="text-[12px] text-ink-faint">
                    {guide.meta} · {guide.time}
                  </p>
                </div>
              </div>
              <span className="rounded-full bg-primary/10 px-3 py-1 text-[11px] font-semibold text-primary">
                {guide.steps.length} steps
              </span>
            </div>

            <ol className="mt-4 space-y-3">
              {guide.steps.map((step, index) => (
                <li
                  key={step.title}
                  className="flex gap-4 rounded-[10px] bg-surface-alt/50 p-4 ring-1 ring-line/60"
                >
                  <span className="grid size-8 shrink-0 place-items-center rounded-full bg-surface font-mono text-[12px] font-semibold text-ink-soft ring-1 ring-line">
                    {String(index + 1).padStart(2, "0")}
                  </span>
                  <div className="min-w-0">
                    <h3 className="text-[14px] font-semibold text-ink">{step.title}</h3>
                    <p className="mt-1 text-[13px] leading-relaxed text-ink-soft">
                      {step.body}
                    </p>
                  </div>
                </li>
              ))}
            </ol>

            <div className="mt-5 flex items-start gap-3 rounded-[10px] bg-success/8 p-4 ring-1 ring-success/20">
              <CheckCircle2 size={18} className="mt-0.5 shrink-0 text-success" />
              <div>
                <h3 className="text-[13px] font-semibold text-ink">Check it worked</h3>
                <p className="mt-1 text-[12.5px] leading-relaxed text-ink-soft">
                  {guide.verify}
                </p>
              </div>
            </div>

            {active === "android" ? (
              <div className="mt-3 flex items-start gap-3 rounded-[10px] bg-primary/8 p-4 ring-1 ring-primary/20">
                <Cable size={18} className="mt-0.5 shrink-0 text-primary" />
                <p className="text-[12.5px] leading-relaxed text-ink-soft">
                  Prefer a wired install? The Kontaa client software on a computer
                  can install the new app over USB with ADB — use the one-paste
                  installer below.
                </p>
              </div>
            ) : null}
          </section>

          <aside className="space-y-4">
            <div className="rounded-[12px] bg-surface p-5 ring-1 ring-card-bd">
              <h2 className="flex items-center gap-2 text-[13px] font-bold text-ink">
                <Info size={15} className="text-primary" />
                Before you start
              </h2>
              <ul className="mt-3 space-y-2.5">
                {BEFORE.map(({ icon: Icon, text }) => (
                  <li key={text} className="flex items-center gap-2.5 text-[12.5px] text-ink-soft">
                    <Icon size={15} className="shrink-0 text-ink-faint" />
                    {text}
                  </li>
                ))}
              </ul>
            </div>

            <div className="rounded-[12px] bg-surface p-5 ring-1 ring-card-bd">
              <h2 className="flex items-center gap-2 text-[13px] font-bold text-ink">
                <CircleHelp size={15} className="text-primary" />
                If something goes wrong
              </h2>
              <p className="mt-2 text-[12.5px] leading-relaxed text-ink-soft">
                {guide.tip}
              </p>
              <p className="mt-2 text-[12.5px] leading-relaxed text-ink-soft">
                Still stuck? Send your school administrator the version shown in
                Settings → About.
              </p>
            </div>
          </aside>
        </div>

        {active === "android" ? (
          <section
            aria-label="One-paste installer"
            className="rounded-[12px] bg-surface p-5 shadow-card ring-1 ring-card-bd sm:p-6"
          >
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div className="flex items-start gap-3">
                <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-primary/10 text-primary">
                  <Cable size={18} />
                </span>
                <div>
                  <h2 className="text-[15px] font-bold text-ink">
                    One-paste installer for Android
                  </h2>
                  <p className="mt-1 max-w-2xl text-[13px] leading-relaxed text-ink-soft">
                    The Kontaa client software can install the new Android app over
                    USB with ADB. On Windows, open PowerShell as administrator. On
                    Linux, open a terminal with the phone connected, then paste a
                    single command.
                  </p>
                </div>
              </div>
              <div
                role="tablist"
                aria-label="Installer platform"
                className="inline-flex rounded-lg bg-surface-alt p-1 ring-1 ring-line"
              >
                {(["windows", "linux"] as const).map((item) => (
                  <button
                    key={item}
                    type="button"
                    role="tab"
                    aria-selected={installPlatform === item}
                    onClick={() => {
                      setInstallPlatform(item);
                      setCopied(false);
                    }}
                    className={`flex items-center gap-1.5 rounded-md px-3 py-1.5 text-[12px] font-medium transition ${
                      installPlatform === item
                        ? "bg-surface text-ink shadow-sm ring-1 ring-line"
                        : "text-ink-faint hover:text-ink"
                    }`}
                  >
                    <Image
                      src={item === "windows" ? "/brand/windows.svg" : "/brand/linux.svg"}
                      alt=""
                      width={14}
                      height={14}
                      unoptimized
                      className="size-3.5"
                    />
                    {item === "windows" ? "Windows" : "Linux"}
                  </button>
                ))}
              </div>
            </div>

            <div className="mt-4 overflow-hidden rounded-[10px] bg-[#050505] ring-1 ring-white/10">
              <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/[0.07] px-3 py-2">
                <p className="flex items-center gap-2 font-mono text-[10.5px] uppercase tracking-[0.12em] text-[#7d8aa0]">
                  <Terminal size={13} className="text-[#8ea2ff]" />
                  {installPlatform === "windows"
                    ? "PowerShell · run as administrator"
                    : "Terminal · Linux"}
                </p>
                <button
                  type="button"
                  disabled={!origin}
                  onClick={() => void copyCommand()}
                  className="inline-flex min-h-8 items-center gap-1.5 rounded-md bg-white/[0.06] px-2.5 font-mono text-[11px] text-[#d9deea] ring-1 ring-white/10 transition hover:bg-white/10 disabled:opacity-50"
                >
                  {copied ? <Check size={13} /> : <Copy size={13} />}
                  {copied ? "Copied" : "Copy command"}
                </button>
              </div>
              <pre className="overflow-x-auto p-4 font-mono text-[11.5px] leading-relaxed text-[#d6dfec] sm:text-[12.5px]">
                <code>
                  {origin ? (
                    commandLines.map((line, index) => (
                      <div key={index} className="whitespace-pre">
                        <span className="mr-2 select-none text-[#7ee787]">
                          {index === 0 ? (
                            installPlatform === "windows" ? "PS>" : "$"
                          ) : (
                            <span className="text-[#2f3a4d]">··</span>
                          )}
                        </span>
                        {line}
                      </div>
                    ))
                  ) : (
                    <span className="text-[#7d8aa0]">Preparing the secure installer link…</span>
                  )}
                </code>
              </pre>
            </div>

            {copyError ? (
              <p className="mt-2 text-[12px] text-danger">{copyError}</p>
            ) : null}

            <p className="mt-3 text-[12px] leading-relaxed text-ink-faint">
              The installer verifies the release checksum and replaces the app with
              the latest build. Follow its prompts: it backs up school data before
              touching the phone, asks you to confirm, and only updates the phone
              you choose. Approve the USB debugging prompt and keep the phone
              unlocked during the install.
            </p>
          </section>
        ) : (
          <section
            aria-label="One-paste updater"
            className="rounded-[12px] bg-surface p-5 shadow-card ring-1 ring-card-bd sm:p-6"
          >
            <div className="flex items-start gap-3">
              <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-primary/10 text-primary">
                <Terminal size={18} />
              </span>
              <div>
                <h2 className="text-[15px] font-bold text-ink">
                  One-paste updater for {active === "windows" ? "Windows" : "Linux"}
                </h2>
                <p className="mt-1 max-w-2xl text-[13px] leading-relaxed text-ink-soft">
                  {active === "windows"
                    ? "Open PowerShell as administrator and paste the command below. It downloads the latest build from the Kontaa server and runs the installer silently."
                    : "Open a terminal and paste the command below. It fetches the latest build and runs the installer. You may be asked for your password to complete the install."}
                </p>
              </div>
            </div>

            <div className="mt-4 overflow-hidden rounded-[10px] bg-[#050505] ring-1 ring-white/10">
              <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/[0.07] px-3 py-2">
                <p className="flex items-center gap-2 font-mono text-[10.5px] uppercase tracking-[0.12em] text-[#7d8aa0]">
                  <Terminal size={13} className="text-[#8ea2ff]" />
                  {active === "windows" ? "PowerShell · run as administrator" : "Terminal · Linux"}
                </p>
                <button
                  type="button"
                  onClick={() => void copyUpdaterCommand()}
                  className="inline-flex min-h-8 items-center gap-1.5 rounded-md bg-white/[0.06] px-2.5 font-mono text-[11px] text-[#d9deea] ring-1 ring-white/10 transition hover:bg-white/10"
                >
                  {copiedUpdater ? <Check size={13} /> : <Copy size={13} />}
                  {copiedUpdater ? "Copied" : "Copy command"}
                </button>
              </div>
              <pre className="overflow-x-auto p-4 font-mono text-[11.5px] leading-relaxed text-[#d6dfec] sm:text-[12.5px]">
                <code>
                  {updaterLines.map((line, index) => (
                    <div key={index} className="whitespace-pre">
                      <span className="mr-2 select-none text-[#7ee787]">
                        {index === 0 ? (
                          active === "windows" ? "PS>" : "$"
                        ) : (
                          <span className="text-[#2f3a4d]">··</span>
                        )}
                      </span>
                      {line}
                    </div>
                  ))}
                </code>
              </pre>
            </div>

            {copyUpdaterError ? (
              <p className="mt-2 text-[12px] text-danger">{copyUpdaterError}</p>
            ) : null}

            <p className="mt-3 text-[12px] leading-relaxed text-ink-faint">
              The updater checks the Kontaa server for the latest version, downloads
              it, and replaces the current installation. Your sign-in and school
              records are preserved. Keep the computer connected to power and the
              internet during the update.
            </p>
          </section>
        )}

        <footer className="pb-4 text-center text-[12px] text-white/55">
          Kontaa school management · Shared securely by your school administrator
        </footer>
      </div>
    </main>
  );
}

function Badge({ children }: { children: React.ReactNode }) {
  return (
    <span className="rounded-full bg-surface-alt px-3 py-1.5 text-[11px] font-medium text-ink-soft ring-1 ring-line">
      {children}
    </span>
  );
}
