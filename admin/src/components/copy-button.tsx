"use client";

import { useState } from "react";
import { Check, Copy } from "lucide-react";

import { Button } from "./ui";

/**
 * Copies a licence key to the clipboard.
 *
 * `navigator.clipboard` only exists in a secure context, and a school running
 * the panel on a plain http LAN address is not one, so there is a
 * textarea-and-paste fallback. Without it the key would simply refuse to copy
 * and the operator would be left selecting text by hand.
 */
export function CopyButton({
  text,
  label = "Copy key",
}: {
  text: string;
  label?: string;
}) {
  const [done, setDone] = useState(false);

  async function copy() {
    try {
      await copyText(text);
      setDone(true);
      setTimeout(() => setDone(false), 2000);
    } catch {
      // Leave the button unchanged; the key is on screen to select anyway.
    }
  }

  return (
    <Button type="button" tone={done ? "primary" : "default"} onClick={copy}>
      {done ? "Copied" : label}
    </Button>
  );
}

/**
 * A quiet icon-only version, for copying a short value that already sits on
 * screen — an email address, a key, an id.
 */
export function CopyIconButton({
  text,
  label = "Copy",
  className = "",
}: {
  text: string;
  label?: string;
  className?: string;
}) {
  const [done, setDone] = useState(false);

  async function copy() {
    try {
      await copyText(text);
      setDone(true);
      setTimeout(() => setDone(false), 1500);
    } catch {
      // The value is visible, so the operator can still select it by hand.
    }
  }

  return (
    <button
      type="button"
      onClick={copy}
      title={done ? "Copied" : label}
      aria-label={done ? "Copied" : label}
      className={`inline-flex size-6 shrink-0 items-center justify-center rounded-md text-ink-faint transition hover:bg-surface-alt hover:text-ink ${className}`}
    >
      {done ? <Check size={14} /> : <Copy size={14} />}
    </button>
  );
}

async function copyText(text: string) {
  if (navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text);
      return;
    } catch {
      // Fall through to the LAN-safe path.
    }
  }
  legacyCopy(text);
}

function legacyCopy(text: string) {
  const area = document.createElement("textarea");
  area.value = text;
  area.setAttribute("readonly", "");
  area.style.position = "fixed";
  area.style.left = "-1000px";
  document.body.appendChild(area);
  area.select();
  const ok = document.execCommand("copy");
  document.body.removeChild(area);
  if (!ok) throw new Error("copy was blocked");
}
