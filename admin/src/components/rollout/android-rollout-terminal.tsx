"use client";

import { useState, useSyncExternalStore } from "react";
import { Check, Copy, Terminal } from "lucide-react";

type Platform = "linux" | "windows";

const subscribeToLocation = () => () => {};
const getClientOrigin = () => window.location.origin;
const getServerOrigin = () => "";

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
      className="overflow-hidden rounded-2xl bg-[#11141b] text-[#e7eaf0] shadow-[0_24px_70px_-35px_rgba(0,0,0,.8)] ring-1 ring-[#303744]"
    >
      <header className="flex flex-wrap items-center justify-between gap-3 border-b border-[#2b303a] bg-[#191d26] px-4 py-3 sm:px-5">
        <div className="flex items-center gap-3">
          <div className="flex gap-1.5" aria-hidden="true">
            <span className="size-2.5 rounded-full bg-[#ff5f57]" />
            <span className="size-2.5 rounded-full bg-[#febc2e]" />
            <span className="size-2.5 rounded-full bg-[#28c840]" />
          </div>
          <Terminal size={16} className="text-[#9ca9ff]" />
          <span className="font-mono text-[12px] text-[#aeb6c5]">
            kontaa <span className="text-[#697487]">/</span> android rollout
          </span>
        </div>
        <div
          aria-label="Choose operating system"
          className="inline-flex rounded-lg bg-[#10131a] p-1 ring-1 ring-[#303744]"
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
              className={`rounded-md px-3 py-1.5 font-mono text-[11px] transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff] ${
                platform === item
                  ? "bg-[#30384a] text-white"
                  : "text-[#8993a3] hover:text-white"
              }`}
            >
              {item === "windows" ? "Windows" : "Linux"}
            </button>
          ))}
        </div>
      </header>

      <div className="space-y-4 p-4 sm:p-5">
        <div>
          <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
            <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-[#8792a4]">
              {platform === "windows" ? "PowerShell · run as administrator" : "Linux · open Terminal"}
            </p>
            <button
              type="button"
              disabled={!installerUrl}
              onClick={() => void copy(command, "command")}
              className="inline-flex min-h-8 items-center gap-1.5 rounded-md bg-[#252b36] px-2.5 font-mono text-[11px] text-[#d9deea] ring-1 ring-[#394252] transition hover:bg-[#303847] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff] disabled:opacity-50"
            >
              {copied === "command" ? <Check size={13} /> : <Copy size={13} />}
              {copied === "command" ? "Copied" : "Copy command"}
            </button>
          </div>
          <pre className="overflow-x-auto rounded-lg bg-[#0b0e13] p-3.5 font-mono text-[11px] leading-relaxed text-[#b8e4c8] ring-1 ring-[#282e38] sm:text-[12px]">
            <code>
              <span className="mr-2 text-[#91a0b7]">
                {platform === "windows" ? "PS>" : "$"}
              </span>
              {origin ? command : "Preparing the secure share link…"}
            </code>
          </pre>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-2 border-t border-[#2b303a] pt-3">
          <p className="font-mono text-[11px] text-[#8792a4]">
            {platform === "linux"
              ? "Requires curl, Python 3, unzip and Linux x86_64."
              : "Requires Windows PowerShell and an elevated terminal."}
          </p>
          <button
            type="button"
            onClick={() => void copy(scripts[platform], "script")}
            className="inline-flex min-h-8 items-center gap-1.5 rounded-md px-2.5 font-mono text-[11px] text-[#aeb7ff] transition hover:bg-[#252b36] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#aeb7ff]"
          >
            {copied === "script" ? <Check size={13} /> : <Copy size={13} />}
            {copied === "script" ? "Script copied" : "Copy full script to review"}
          </button>
        </div>
        <details className="group rounded-lg border border-[#2b303a]">
          <summary className="cursor-pointer px-3 py-2.5 font-mono text-[11px] text-[#aeb6c5] marker:text-[#9ca9ff] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-[#aeb7ff]">
            Inspect the {platform === "windows" ? "PowerShell" : "Bash"} installer before running
          </summary>
          <pre className="max-h-[420px] overflow-auto border-t border-[#2b303a] p-4 font-mono text-[11px] leading-relaxed text-[#c5ccda]">
            <code>{scripts[platform]}</code>
          </pre>
        </details>
        {error ? <p role="alert" className="text-[12px] text-[#ff9b9b]">{error}</p> : null}
      </div>
    </section>
  );
}
