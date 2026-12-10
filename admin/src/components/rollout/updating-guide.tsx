"use client";

import Image from "next/image";
import { useState } from "react";
import { CheckCircle2, CircleHelp, Clock3, Info, ShieldCheck, Wifi } from "lucide-react";

type DeviceKey = "android" | "windows" | "linux";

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

export function UpdatingGuide() {
  const [active, setActive] = useState<DeviceKey>("android");
  const guide = GUIDES[active];

  return (
    <main className="min-h-screen bg-canvas px-4 py-8 text-ink sm:px-8 sm:py-12">
      <div className="mx-auto max-w-5xl space-y-6">
        <header className="flex items-center justify-between gap-4">
          <span className="flex items-center gap-2 text-[13px] font-semibold tracking-tight">
            <span className="grid size-7 place-items-center rounded-md bg-primary text-[13px] font-bold text-white">
              K
            </span>
            Kontaa
          </span>
          <span className="hidden items-center gap-1.5 rounded-full bg-surface px-3 py-1.5 text-[11px] font-medium text-ink-soft ring-1 ring-line sm:inline-flex">
            <ShieldCheck size={13} className="text-primary" />
            Shared securely by your school
          </span>
        </header>

        <section className="overflow-hidden rounded-[14px] bg-surface p-6 shadow-card ring-1 ring-card-bd sm:p-9">
          <p className="text-[11px] font-bold uppercase tracking-[0.14em] text-primary">
            Updating guide
          </p>
          <h1 className="mt-2 max-w-2xl font-display text-[30px] font-bold leading-tight tracking-tight sm:text-[40px]">
            Keep Kontaa up to date.
          </h1>
          <p className="mt-3 max-w-2xl text-[14px] leading-relaxed text-ink-soft sm:text-[16px]">
            Pick your device and follow a few short steps. Updating keeps your
            records intact and makes sure you have the latest fixes.
          </p>
          <div className="mt-5 flex flex-wrap gap-2">
            <Badge>Records preserved</Badge>
            <Badge>Takes a few minutes</Badge>
            <Badge>No reinstall needed</Badge>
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
                {selected ? (
                  <span
                    aria-hidden
                    className="pointer-events-none absolute inset-0 transition-opacity duration-300"
                    style={{
                      backgroundImage:
                        "linear-gradient(to right, var(--th-card-bd) 1px, transparent 1px), linear-gradient(to bottom, var(--th-card-bd) 1px, transparent 1px)",
                      backgroundSize: "22px 22px",
                      maskImage: "radial-gradient(130% 120% at 100% 0%, #000 30%, transparent 75%)",
                      WebkitMaskImage:
                        "radial-gradient(130% 120% at 100% 0%, #000 30%, transparent 75%)",
                      opacity: 0.9,
                    }}
                  />
                ) : (
                  <span
                    aria-hidden
                    className="pointer-events-none absolute inset-0 opacity-50"
                    style={{
                      backgroundImage:
                        "linear-gradient(to right, var(--th-card-bd) 1px, transparent 1px), linear-gradient(to bottom, var(--th-card-bd) 1px, transparent 1px)",
                      backgroundSize: "22px 22px",
                      maskImage: "radial-gradient(130% 120% at 100% 0%, #000 20%, transparent 70%)",
                      WebkitMaskImage:
                        "radial-gradient(130% 120% at 100% 0%, #000 20%, transparent 70%)",
                    }}
                  />
                )}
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

        <footer className="pb-4 text-center text-[12px] text-ink-faint">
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
