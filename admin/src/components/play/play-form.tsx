"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Button, Field, Input, Notice, Select, Textarea } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import {
  PLAY_LIMITS,
  PLAY_RELEASE_STATUSES,
  PLAY_TRACKS,
  playListingErrors,
  type PlayListing,
} from "@/lib/play/listing";

function counter(value: string, limit: number): string {
  return `${value.trim().length}/${limit}`;
}

/**
 * Edits the Play listing and dispatches the publish workflow.
 *
 * The defaults are the checked-in fastlane metadata, so an operator can press
 * the button without retyping the store page.
 */
export function PlayPublishForm({
  defaults,
  enabled,
}: {
  defaults: PlayListing;
  enabled: boolean;
}) {
  const router = useRouter();
  const [listing, setListing] = useState<PlayListing>(defaults);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  function update<K extends keyof PlayListing>(key: K, value: PlayListing[K]) {
    setListing((current) => ({ ...current, [key]: value }));
    setError("");
    setDone("");
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const errors = playListingErrors(listing);
    if (errors.length) {
      setError(errors.join(" "));
      return;
    }
    setBusy(true);
    setError("");
    setDone("");
    try {
      const result = await api<{ url: string; workflow: string; ref: string }>(
        "/api/play/publish",
        { body: listing },
      );
      setDone(
        `Started ${result.workflow} on ${result.ref}. Track: ${listing.track}, ` +
          `status: ${listing.releaseStatus}. Follow it on GitHub.`,
      );
      router.refresh();
    } catch (cause) {
      setError(cause instanceof ApiError ? cause.message : "The publish could not start.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="space-y-4">
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="App title" hint={counter(listing.title, PLAY_LIMITS.title)}>
          <Input
            value={listing.title}
            onChange={(e) => update("title", e.target.value)}
            maxLength={PLAY_LIMITS.title}
            disabled={busy}
          />
        </Field>
        <Field
          label="Short description"
          hint={counter(listing.shortDescription, PLAY_LIMITS.shortDescription)}
        >
          <Input
            value={listing.shortDescription}
            onChange={(e) => update("shortDescription", e.target.value)}
            maxLength={PLAY_LIMITS.shortDescription}
            disabled={busy}
          />
        </Field>
      </div>

      <Field
        label="Full description"
        hint={counter(listing.fullDescription, PLAY_LIMITS.fullDescription)}
      >
        <Textarea
          value={listing.fullDescription}
          onChange={(e) => update("fullDescription", e.target.value)}
          maxLength={PLAY_LIMITS.fullDescription}
          rows={12}
          disabled={busy}
          className="font-[family-name:var(--font-body)] text-[13.5px] leading-relaxed"
        />
      </Field>

      <Field
        label="What is new in this version"
        hint={counter(listing.releaseNotes, PLAY_LIMITS.releaseNotes)}
      >
        <Textarea
          value={listing.releaseNotes}
          onChange={(e) => update("releaseNotes", e.target.value)}
          maxLength={PLAY_LIMITS.releaseNotes}
          rows={3}
          disabled={busy}
        />
      </Field>

      <div className="grid gap-4 sm:grid-cols-2">
        <Field
          label="Track"
          hint="Production rolls out to every install; internal is the safest first step."
        >
          <Select
            value={listing.track}
            onChange={(e) => update("track", e.target.value as PlayListing["track"])}
            disabled={busy}
          >
            {PLAY_TRACKS.map((track) => (
              <option key={track} value={track}>
                {track}
              </option>
            ))}
          </Select>
        </Field>
        <Field
          label="Release status"
          hint="Draft waits in Play Console for review before it reaches testers."
        >
          <Select
            value={listing.releaseStatus}
            onChange={(e) =>
              update("releaseStatus", e.target.value as PlayListing["releaseStatus"])
            }
            disabled={busy}
          >
            {PLAY_RELEASE_STATUSES.map((status) => (
              <option key={status} value={status}>
                {status}
              </option>
            ))}
          </Select>
        </Field>
      </div>

      <label className="flex items-start gap-2.5 rounded-[12px] bg-surface-alt px-4 py-3 text-[13.5px] text-ink-soft ring-1 ring-line">
        <input
          type="checkbox"
          checked={listing.generateScreenshots}
          onChange={(e) => update("generateScreenshots", e.target.checked)}
          disabled={busy}
          className="mt-0.5 size-4 accent-[var(--primary)]"
        />
        <span>
          Generate phone screenshots from the app and upload them with the listing.
          Leave this off to keep the screenshots already on the Play listing.
        </span>
      </label>

      {error ? <Notice tone="error">{error}</Notice> : null}
      {done ? <Notice tone="ok">{done}</Notice> : null}

      <Button type="submit" tone="primary" disabled={busy || !enabled}>
        {busy ? "Starting…" : "Publish to Play Store"}
      </Button>
    </form>
  );
}
