"use client";

import { useEffect, useId, useState } from "react";
import { createPortal } from "react-dom";

import { Button, Input } from "./ui";

/**
 * A confirmation the operator has to type.
 *
 * Disabling a school’s last admin or deleting a record is not recoverable from
 * this panel, so the button only works once the target’s own identifier has
 * been entered — the same trick the app uses for its destructive sheets, and
 * the reason a stray click cannot cost a school its accounts.
 */
export function ConfirmDialog({
  title,
  detail,
  /** The exact text that unlocks the action, usually an id or a code. */
  expect,
  confirmLabel,
  tone = "danger",
  busy = false,
  note,
  onCancel,
  onConfirm,
}: {
  title: string;
  detail: string;
  expect: string;
  confirmLabel: string;
  tone?: "danger" | "primary";
  busy?: boolean;
  /** Asks for a written reason before the action is allowed. */
  note?: { label: string; placeholder?: string; minLength?: number };
  onCancel: () => void;
  onConfirm: (note?: string) => void;
}) {
  const [typed, setTyped] = useState("");
  const [reason, setReason] = useState("");
  const heading = useId();

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape" && !busy) onCancel();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [busy, onCancel]);

  const noteLength = note?.minLength ?? 0;
  const noteReady = !note || reason.trim().length >= noteLength;
  const ready = typed.trim() === expect && noteReady && !busy;

  // Portal to <body>: panel cards create their own stacking context (isolate),
  // so a dialog rendered inside one would sit behind the next panel.
  return typeof document === "undefined" ? null : createPortal(
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/65 p-4 backdrop-blur-sm"
      role="dialog"
      aria-modal="true"
      aria-labelledby={heading}
    >
      <div className="w-full max-w-lg rounded-[18px] bg-dropdown shadow-pop ring-1 ring-card-bd">
        <h2 id={heading} className="px-5 pt-5 text-[18px] font-bold">
          {title}
        </h2>
        <div className="space-y-4 px-5 py-4">
          <p className="text-[14px] text-ink-soft">{detail}</p>
          {note ? (
            <label className="block">
              <span className="mb-1.5 block text-[12px] font-medium text-ink-soft">
                {note.label}
              </span>
              <textarea
                value={reason}
                onChange={(event) => setReason(event.target.value)}
                placeholder={note.placeholder}
                className="min-h-[88px] w-full rounded-[10px] bg-inset p-3 text-[14px] text-ink ring-1 ring-line outline-none focus:ring-2 focus:ring-primary/70"
              />
            </label>
          ) : null}
          <p className="text-[12.5px] text-ink-soft">
            Type <span className="font-mono text-ink">{expect}</span> to confirm
          </p>
          <Input
            autoFocus
            value={typed}
            spellCheck={false}
            onChange={(event) => setTyped(event.target.value)}
            aria-label={`Confirmation for ${title}`}
          />
        </div>
        <div className="flex justify-end gap-2 border-t border-divider px-5 py-4">
          <Button type="button" tone="quiet" onClick={onCancel} disabled={busy}>
            Cancel
          </Button>
          <Button type="button" tone={tone} onClick={() => onConfirm(reason.trim())} disabled={!ready}>
            {busy ? "Working…" : confirmLabel}
          </Button>
        </div>
      </div>
    </div>,
    document.body,
  );
}
