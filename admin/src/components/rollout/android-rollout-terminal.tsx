"use client";

import Image from "next/image";
import { useState, useSyncExternalStore } from "react";
import { Check, ChevronDown, Copy, FileCode2, ShieldCheck, Terminal } from "lucide-react";

type Platform = "linux" | "windows";

const subscribeToLocation = () => () => {};
const getClientOrigin = () => window.location.origin;
const getServerOrigin = () => "";

const PROMPT: Record<Platform, string> = { windows: "PS>", linux: "$" };

const REQUIREMENTS: Record<Platform, string[]> = {
  windows: ["PowerShell", "Administrator", "curl.exe"],
  linux: ["curl", "Python 3", "unzip", "x86_64"],
};

/** Colours quoted paths (the installer URL) so the command reads at a glance. */
function HighlightedLine({ line }: { line: string }) {
  return (
    <>
      {line.split(/('[^']*')/g).map((part, index) =>
        part.startsWith("'") ? (
          <span key={index} className="text-[#79c0ff]">
            {part}
          </span>
        ) : (
          <span key={index}>{part}</span>
        ),
      )}
    </>
  );
}

export function AndroidRolloutTerminal({
  token,
  scripts,
}: {
  token: string;
  scripts: Record<Platform, string>;
}) {
  const [platform, setPlatform] = useState<Platform>("windows");
  const [copied, setCopied] = useState("");
  const [error, setError] = useState("");
  const origin = useSyncExternalStore(
    subscribeToLocation,
    getClientOrigin,
    getServerOrigin,
  );

  const installerUrl = origin
    ? `${origin}/share/android-install/${encodeURIComponent(token)}/installer/${platform}`
    : "";
  const command =
    platform === "linux"
      ? `curl -fsSL '${installerUrl}' | bash`
      : `$script = Join-Path $env:TEMP 'kontaa-install.ps1'\ncurl.exe -fsSL '${installerUrl}' -o $script\nif ($LASTEXITCODE -eq 0) { powershell.exe -ExecutionPolicy Bypass -File $script }`;
  const lines = command.split("\n");

  async function copy(value: string, label: string) {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(label);
      setError("");
      window.setTimeout(() => setCopied(""), 2200);
    } catch (cause) {
      setCopied("");
      setError(cause instanceof Error ? cause.message : "Clipboard access failed.");
    }
  }

  return (
    <section
      aria-label="Android installer terminal"
      className="relative overflow-hidden rounded-[22px] bg-black text-[#dfe6f2] shadow-[0_30px_80px_-40px_rgba(20,40,120,.9)] ring-1 ring-white/10"
    >
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 bg-[radial-gradient(80%_60%_at_15%_0%,rgba(122,150,255,.18),transparent_60%),radial-gradient(55%_55%_at_100%_100%,rgba(61,220,132,.12),transparent_60%)]"
      />

      <header className="relative flex flex-wrap items-center justify-between gap-3 border-b border-white/[0.07] bg-white/[0.02] px-4 py-3 backdrop-blur sm:px-5">
        <div className="flex items-center gap-3">
          <div className="flex gap-1.5" aria-hidden="true">
            <span className="size-2.5 rounded-full bg-[#ff5f57]" />
            <span className="size-2.5 rounded-full bg-[#febc2e]" />
            <span className="size-2.5 rounded-full bg-[#28c840]" />
          </div>
          <div className="flex items-center gap-1.5 font-mono text-[12px]">
            <Terminal size={15} className="text-[#8ea2ff]" />
            <span className="text-[#aab6cc]">kontaa</span>
            <span className="text-[#4d5a70]">/</span>
            <span className="text-[#8ea2ff]">android rollout</span>
          </div>
          <span className="hidden items-center gap-1.5 rounded-full bg-[#3ddc84]/10 px-2 py-0.5 font-mono text-[10px] uppercase tracking-[0.1em] text-[#7ee7a6] ring-1 ring-[#3ddc84]/20 sm:inline-flex">
            <ShieldCheck size={11} /> secure
          </span>
        </div>

        <div
          aria-label="Choose operating system"
          className="inline-flex rounded-xl bg-black/30 p-1 ring-1 ring-white/10"
        >
          {(["windows", "linux"] as const).map((item) => (
            <button
              key={item}
              type="button"
              onClick={() => {
                setPlatform(item);
                setCopied("");
              }}
              aria-pressed={platform === item}
              className={`flex items-center gap-1.5 rounded-lg px-3 py-1.5 font-mono text-[11px] transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff] ${
                platform === item
                  ? "bg-white/10 text-white shadow-[inset_0_1px_0_rgba(255,255,255,.08)]"
                  : "text-[#8993a3] hover:text-white"
              }`}
            >
              <Image
                src={item === "windows" ? "/brand/windows.svg" : "/brand/linux.svg"}
                alt=""
                width={12}
                height={12}
                unoptimized
                className="size-3"
              />
              {item === "windows" ? "Windows" : "Linux"}
            </button>
          ))}
        </div>
      </header>

      <div className="relative space-y-4 p-4 sm:p-5">
        <div className="overflow-hidden rounded-xl bg-[#050505] ring-1 ring-white/[0.07]">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/[0.06] px-3 py-2">
            <p className="flex items-center gap-2 font-mono text-[10px] uppercase tracking-[0.14em] text-[#7d8aa0]">
              <span className="size-1.5 rounded-full bg-[#e3b341]" />
              {platform === "windows"
                ? "PowerShell · run as administrator"
                : "Linux · open terminal"}
            </p>
            <button
              type="button"
              disabled={!installerUrl}
              onClick={() => void copy(command, "command")}
              className="inline-flex min-h-8 items-center gap-1.5 rounded-md bg-white/[0.06] px-2.5 font-mono text-[11px] text-[#d9deea] ring-1 ring-white/10 transition hover:bg-white/10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff] disabled:opacity-50"
            >
              {copied === "command" ? <Check size={13} /> : <Copy size={13} />}
              {copied === "command" ? "Copied" : "Copy command"}
            </button>
          </div>

          <pre className="overflow-x-auto p-4 font-mono text-[11.5px] leading-relaxed text-[#d6dfec] sm:text-[12.5px]">
            <code>
              {origin ? (
                lines.map((line, index) => (
                  <div key={index} className="whitespace-pre">
                    <span className="mr-2 select-none">
                      {index === 0 ? (
                        <span className="text-[#7ee787]">{PROMPT[platform]}</span>
                      ) : (
                        <span className="text-[#2f3a4d]">··</span>
                      )}
                    </span>
                    <HighlightedLine line={line} />
                    {index === lines.length - 1 ? (
                      <span className="terminal-caret" aria-hidden="true" />
                    ) : null}
                  </div>
                ))
              ) : (
                <span className="text-[#7d8aa0]">Preparing the secure share link…</span>
              )}
            </code>
          </pre>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-1.5 font-mono text-[10.5px] text-[#7d8aa0]">
            {REQUIREMENTS[platform].map((item) => (
              <span
                key={item}
                className="rounded-md bg-white/[0.04] px-2 py-1 ring-1 ring-white/[0.06]"
              >
                {item}
              </span>
            ))}
          </div>
          <button
            type="button"
            onClick={() => void copy(scripts[platform], "script")}
            className="inline-flex min-h-8 items-center gap-1.5 rounded-md px-2.5 font-mono text-[11px] text-[#8ea2ff] transition hover:bg-white/[0.06] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff]"
          >
            {copied === "script" ? <Check size={13} /> : <Copy size={13} />}
            {copied === "script" ? "Script copied" : "Copy full script"}
          </button>
        </div>

        <details className="group overflow-hidden rounded-xl bg-[#050505] ring-1 ring-white/[0.07]">
          <summary className="flex cursor-pointer list-none items-center justify-between gap-2 px-3 py-2.5 font-mono text-[11px] text-[#aab6cc] marker:content-none focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-[#aeb7ff]">
            <span className="flex items-center gap-2">
              <FileCode2 size={14} className="text-[#8ea2ff]" />
              Inspect the {platform === "windows" ? "PowerShell" : "Bash"} installer
            </span>
            <ChevronDown size={14} className="transition group-open:rotate-180" />
          </summary>
          <pre className="max-h-[420px] overflow-auto border-t border-white/[0.06] p-4 font-mono text-[11px] leading-relaxed text-[#c6d0e0]">
            <code>{scripts[platform]}</code>
          </pre>
        </details>

        {error ? (
          <p role="alert" className="text-[12px] text-[#ff9b9b]">
            {error}
          </p>
        ) : null}
      </div>
    </section>
  );
}
