"use client";

import { useState } from "react";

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
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        legacyCopy(text);
      }
      setDone(true);
      setTimeout(() => setDone(false), 2000);
    } catch {
      try {
        legacyCopy(text);
        setDone(true);
        setTimeout(() => setDone(false), 2000);
      } catch {
        // Leave the button unchanged; the key is on screen to select anyway.
      }
    }
  }

  return (
    <Button type="button" tone={done ? "primary" : "default"} onClick={copy}>
      {done ? "Copied" : label}
    </Button>
  );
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
