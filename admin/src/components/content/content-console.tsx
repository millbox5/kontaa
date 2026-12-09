"use client";

import {
  CheckCircle2,
  ImagePlus,
  Info,
  Megaphone,
  Plus,
  Sparkles,
  TriangleAlert,
  X,
  type LucideIcon,
} from "lucide-react";
import { useCallback, useRef, useState, type FormEvent } from "react";

import { Button, Empty, Field, Input, Notice, Panel, Pill, Select, Textarea } from "@/components/ui";
import { api, ApiError, CSRF_HEADER, csrfToken } from "@/lib/api-client";
import type {
  Announcement,
  AnnouncementInput,
  AnnouncementKind,
  AppContentOverview,
  Illustration,
} from "@/lib/content/server";

/** Languages offered as one-click tabs; any other code can be added. */
const PRESET_LANGUAGES: { code: string; name: string }[] = [
  { code: "en", name: "English" },
  { code: "rw", name: "Kinyarwanda" },
  { code: "fr", name: "Français" },
  { code: "sw", name: "Kiswahili" },
];
const LANGUAGE_CODE = /^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$/;
const RTL = new Set(["ar", "he", "fa", "ur", "ps", "yi", "dv", "ckb"]);
const TITLE_MAX = 120;
const BODY_MAX = 600;
const IMAGE_TYPES = ["image/png", "image/jpeg", "image/webp", "image/gif", "image/svg+xml"];

/** Same colours and icons as the bar in the app. */
const KIND_STYLE: Record<AnnouncementKind, { label: string; icon: LucideIcon; bar: string; accent: string }> = {
  info: { label: "Information", icon: Info, bar: "bg-[#E8F1FD] text-[#16406F] ring-[#BCD6F6]", accent: "text-[#1F6FD1]" },
  update: { label: "Update", icon: Sparkles, bar: "bg-[#EEF7E4] text-[#2F4F12] ring-[#CBE6AC]", accent: "text-[#5A9A14]" },
  warning: { label: "Warning", icon: TriangleAlert, bar: "bg-[#FDF3DF] text-[#6B4A07] ring-[#F2D9A2]", accent: "text-[#C98A0B]" },
  success: { label: "Good news", icon: CheckCircle2, bar: "bg-[#E5F6EE] text-[#174F35] ring-[#B5E3CC]", accent: "text-[#1E9A62]" },
};

const STATE_TONE: Record<Announcement["state"], "active" | "pending" | "neutral" | "revoked"> = {
  live: "active",
  scheduled: "pending",
  paused: "neutral",
  ended: "revoked",
};

function languageName(code: string): string {
  const preset = PRESET_LANGUAGES.find((item) => item.code === code);
  if (preset) return preset.name;
  try {
    return new Intl.DisplayNames(["en"], { type: "language" }).of(code) ?? code;
  } catch {
    return code;
  }
}

function isRtl(code: string): boolean {
  return RTL.has(code.split("-")[0]);
}

/** ISO timestamp to the value a datetime-local input expects (local time). */
function toLocalInput(iso: string | null): string {
  if (!iso) return "";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function fromLocalInput(value: string): string | null {
  if (!value) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

function when(iso: string | null): string {
  if (!iso) return "";
  return new Date(iso).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
}

function bytes(size: number): string {
  if (size < 1024) return `${size} B`;
  if (size < 1024 * 1024) return `${(size / 1024).toFixed(0)} KB`;
  return `${(size / 1024 / 1024).toFixed(1)} MB`;
}

function message(cause: unknown): string {
  return cause instanceof ApiError || cause instanceof Error ? cause.message : "Something went wrong.";
}

export function ContentConsole({ initial }: { initial: AppContentOverview }) {
  const [overview, setOverview] = useState(initial);

  const refresh = useCallback(async () => {
    setOverview(await api<AppContentOverview>("/api/content"));
  }, []);

  return (
    <div className="space-y-6">
      <IllustrationPanel
        illustration={overview.illustration}
        maxBytes={overview.maxImageBytes}
        onChange={refresh}
      />
      <AnnouncementsPanel announcements={overview.announcements} onChange={refresh} />
    </div>
  );
}

// --------------------------------------------------------------------------- //
// Illustration
// --------------------------------------------------------------------------- //

function IllustrationPanel({
  illustration,
  maxBytes,
  onChange,
}: {
  illustration: Illustration | null;
  maxBytes: number;
  onChange: () => Promise<void>;
}) {
  const input = useRef<HTMLInputElement>(null);
  const [file, setFile] = useState<File | null>(null);
  const [localPreview, setLocalPreview] = useState("");
  const [alt, setAlt] = useState(illustration?.alt ?? "");
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  const published = illustration ? `/api/content/illustration?v=${illustration.version}` : "";
  const shown = localPreview || published;

  function choose(picked: File | undefined) {
    setError("");
    setDone("");
    if (!picked) return;
    if (!IMAGE_TYPES.includes(picked.type)) {
      setError("Choose a PNG, JPEG, WebP, GIF or SVG image.");
      return;
    }
    if (picked.size > maxBytes) {
      setError(`That image is ${bytes(picked.size)}; the limit is ${bytes(maxBytes)}.`);
      return;
    }
    if (localPreview) URL.revokeObjectURL(localPreview);
    setFile(picked);
    setLocalPreview(URL.createObjectURL(picked));
  }

  function clearChoice() {
    if (localPreview) URL.revokeObjectURL(localPreview);
    setFile(null);
    setLocalPreview("");
    if (input.current) input.current.value = "";
  }

  async function run(label: string, action: () => Promise<unknown>, ok: string) {
    setBusy(label);
    setError("");
    setDone("");
    try {
      await action();
      await onChange();
      setDone(ok);
    } catch (cause) {
      setError(message(cause));
    } finally {
      setBusy("");
    }
  }

  async function upload() {
    if (!file) return;
    await run(
      "upload",
      async () => {
        const query = alt.trim() ? `?alt=${encodeURIComponent(alt.trim())}` : "";
        const response = await fetch(`/api/content/illustration${query}`, {
          method: "PUT",
          headers: { "content-type": file.type, [CSRF_HEADER]: csrfToken() },
          body: file,
        });
        if (!response.ok) {
          const payload = (await response.json().catch(() => ({}))) as { error?: string };
          throw new Error(payload.error ?? `The panel replied ${response.status}.`);
        }
        clearChoice();
      },
      "Published. Apps show the new illustration within five minutes.",
    );
  }

  return (
    <Panel
      title="Dashboard illustration"
      description="Shown beside the greeting at the top of the app's dashboard. A wide image works best (about 3:2, transparent PNG or SVG). Until you publish one, the app shows its built-in drawing."
      actions={
        illustration ? (
          <Pill tone={illustration.enabled ? "active" : "neutral"}>
            {illustration.enabled ? "Showing" : "Hidden"}
          </Pill>
        ) : null
      }
    >
      <div className="grid gap-6 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]">
        <HeroPreview image={shown} alt={alt} dimmed={!!illustration && !illustration.enabled && !localPreview} />

        <div className="space-y-4">
          <button
            type="button"
            onClick={() => input.current?.click()}
            onDragOver={(event) => event.preventDefault()}
            onDrop={(event) => {
              event.preventDefault();
              choose(event.dataTransfer.files[0]);
            }}
            className="flex w-full flex-col items-center justify-center gap-2 rounded-[12px] border border-dashed border-line-strong bg-inset px-4 py-6 text-center text-[13.5px] text-ink-soft transition-colors hover:border-primary hover:text-ink"
          >
            <ImagePlus className="size-6 text-primary" aria-hidden />
            {file ? (
              <span className="font-medium text-ink">
                {file.name} · {bytes(file.size)}
              </span>
            ) : (
              <span>Drop your illustration here, or click to choose</span>
            )}
            <span className="text-[12px] text-ink-faint">PNG, JPEG, WebP, GIF or SVG · up to {bytes(maxBytes)}</span>
          </button>
          <input
            ref={input}
            type="file"
            accept={IMAGE_TYPES.join(",")}
            className="hidden"
            onChange={(event) => choose(event.target.files?.[0])}
          />

          <Field label="Description" hint="Read aloud by screen readers. Keep it short.">
            <Input
              value={alt}
              maxLength={200}
              onChange={(event) => setAlt(event.target.value)}
              placeholder="Students and teachers in a classroom"
            />
          </Field>

          <div className="flex flex-wrap gap-2">
            {file ? (
              <>
                <Button tone="primary" disabled={!!busy} onClick={upload}>
                  {busy === "upload" ? "Publishing…" : "Publish illustration"}
                </Button>
                <Button tone="quiet" disabled={!!busy} onClick={clearChoice}>
                  Cancel
                </Button>
              </>
            ) : null}
            {illustration && !file ? (
              <>
                {alt.trim() !== illustration.alt ? (
                  <Button
                    tone="primary"
                    disabled={!!busy}
                    onClick={() =>
                      run("alt", () => api("/api/content", { body: { action: "illustration", alt: alt.trim() } }), "Description saved.")
                    }
                  >
                    Save description
                  </Button>
                ) : null}
                <Button
                  disabled={!!busy}
                  onClick={() =>
                    run(
                      "toggle",
                      () => api("/api/content", { body: { action: "illustration", enabled: !illustration.enabled } }),
                      illustration.enabled ? "Hidden. Apps go back to the built-in drawing." : "Showing again.",
                    )
                  }
                >
                  {illustration.enabled ? "Hide from apps" : "Show in apps"}
                </Button>
                <Button
                  tone="danger"
                  disabled={!!busy}
                  onClick={() => {
                    if (!window.confirm("Remove the published illustration? Apps go back to the built-in drawing.")) return;
                    void run("remove", () => api("/api/content", { body: { action: "remove-illustration" } }), "Removed.");
                  }}
                >
                  Remove
                </Button>
              </>
            ) : null}
          </div>

          {illustration ? (
            <p className="text-[12px] text-ink-faint">
              {illustration.format.toUpperCase()} · {bytes(illustration.size)} · published {when(illustration.updatedAt)}
              {illustration.updatedBy ? ` by ${illustration.updatedBy}` : ""}
            </p>
          ) : null}
          {error ? <Notice tone="error">{error}</Notice> : null}
          {done ? <Notice tone="ok">{done}</Notice> : null}
        </div>
      </div>
    </Panel>
  );
}

/** A small likeness of the dashboard's top card, so the image is judged in place. */
function HeroPreview({ image, alt, dimmed }: { image: string; alt: string; dimmed: boolean }) {
  const today = new Date().toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long" });
  return (
    <div className="overflow-hidden rounded-[14px] bg-white ring-1 ring-[#E3E8DF]">
      <div className="flex items-center gap-2 border-b border-[#EEF1EC] px-4 py-2 text-[11px] text-[#7A8577]">
        <span className="size-2 rounded-full bg-[#72BA1D]" aria-hidden />
        Preview · app dashboard
      </div>
      <div className="flex items-center gap-4 p-5">
        <div className="min-w-0 flex-1">
          <p className="text-[11px] font-medium uppercase tracking-[0.12em] text-[#72BA1D]">{today}</p>
          <p className="mt-1 text-[20px] font-bold leading-tight text-[#1C2A1A]">Good morning</p>
          <p className="mt-0.5 truncate text-[13px] text-[#55624F]">Your school</p>
          <div className="mt-4 flex flex-wrap gap-2">
            {["Record payment", "Add student"].map((label) => (
              <span key={label} className="rounded-[8px] bg-[#F1F6EC] px-2.5 py-1 text-[11px] font-medium text-[#3F6E10]">
                {label}
              </span>
            ))}
          </div>
        </div>
        <div className={`flex h-[130px] w-[42%] shrink-0 items-center justify-center ${dimmed ? "opacity-35" : ""}`}>
          {image ? (
            // eslint-disable-next-line @next/next/no-img-element -- a blob: or proxied URL; next/image adds nothing here
            <img src={image} alt={alt} className="max-h-full max-w-full object-contain" />
          ) : (
            <div className="flex h-full w-full items-center justify-center rounded-[10px] border border-dashed border-[#D5DDD0] text-[11px] text-[#9AA596]">
              Built-in drawing
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

// --------------------------------------------------------------------------- //
// Announcements
// --------------------------------------------------------------------------- //

interface Draft {
  kind: AnnouncementKind;
  languages: string[];
  translations: Record<string, { title: string; body: string }>;
  defaultLanguage: string;
  schoolCode: string;
  linkUrl: string;
  linkLabel: string;
  dismissible: boolean;
  startsAt: string;
  endsAt: string;
}

function emptyDraft(): Draft {
  return {
    kind: "update",
    languages: ["en", "rw", "fr"],
    translations: {},
    defaultLanguage: "en",
    schoolCode: "",
    linkUrl: "",
    linkLabel: "",
    dismissible: true,
    startsAt: "",
    endsAt: "",
  };
}

function draftOf(item: Announcement): Draft {
  const languages = Object.keys(item.translations);
  return {
    kind: item.kind,
    languages: languages.length ? languages : ["en"],
    translations: structuredClone(item.translations),
    defaultLanguage: item.defaultLanguage,
    schoolCode: item.schoolCode,
    linkUrl: item.linkUrl,
    linkLabel: item.linkLabel,
    dismissible: item.dismissible,
    startsAt: toLocalInput(item.startsAt),
    endsAt: toLocalInput(item.endsAt),
  };
}

function filled(draft: Draft): string[] {
  return draft.languages.filter((code) => {
    const text = draft.translations[code];
    return !!text && (text.title.trim() !== "" || text.body.trim() !== "");
  });
}

function AnnouncementsPanel({
  announcements,
  onChange,
}: {
  announcements: Announcement[];
  onChange: () => Promise<void>;
}) {
  const [draft, setDraft] = useState<Draft>(emptyDraft);
  const [editing, setEditing] = useState<Announcement | null>(null);
  const [tab, setTab] = useState("en");
  const [custom, setCustom] = useState("");
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [done, setDone] = useState("");

  const ready = filled(draft);
  const defaultLanguage = ready.includes(draft.defaultLanguage) ? draft.defaultLanguage : ready[0] ?? "en";
  const text = draft.translations[tab] ?? { title: "", body: "" };

  function patch(next: Partial<Draft>) {
    setDraft((current) => ({ ...current, ...next }));
  }

  function writeText(field: "title" | "body", value: string) {
    setDraft((current) => ({
      ...current,
      translations: {
        ...current.translations,
        [tab]: { ...(current.translations[tab] ?? { title: "", body: "" }), [field]: value },
      },
    }));
  }

  function addLanguage(code: string) {
    const clean = code.trim();
    if (!LANGUAGE_CODE.test(clean)) {
      setError("Use a language code such as de, pt, lg or pt-BR.");
      return;
    }
    setError("");
    if (!draft.languages.includes(clean)) {
      if (draft.languages.length >= 12) {
        setError("An announcement can carry at most 12 languages.");
        return;
      }
      patch({ languages: [...draft.languages, clean] });
    }
    setTab(clean);
    setCustom("");
  }

  function removeLanguage(code: string) {
    const languages = draft.languages.filter((item) => item !== code);
    const translations = { ...draft.translations };
    delete translations[code];
    patch({ languages, translations });
    if (tab === code) setTab(languages[0] ?? "en");
  }

  function startEdit(item: Announcement) {
    const next = draftOf(item);
    setEditing(item);
    setDraft(next);
    setTab(next.defaultLanguage in next.translations ? next.defaultLanguage : next.languages[0]);
    setError("");
    setDone("");
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function reset() {
    setEditing(null);
    setDraft(emptyDraft());
    setTab("en");
  }

  async function run(label: string, action: () => Promise<unknown>, ok: string) {
    setBusy(label);
    setError("");
    setDone("");
    try {
      await action();
      await onChange();
      setDone(ok);
      return true;
    } catch (cause) {
      setError(message(cause));
      return false;
    } finally {
      setBusy("");
    }
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (ready.length === 0) {
      setError("Write the announcement in at least one language.");
      return;
    }
    if (draft.linkUrl.trim() && !/^https?:\/\//i.test(draft.linkUrl.trim())) {
      setError("The link must start with https:// or http://.");
      return;
    }
    const startsAt = fromLocalInput(draft.startsAt);
    const endsAt = fromLocalInput(draft.endsAt);
    if (startsAt && endsAt && endsAt <= startsAt) {
      setError("The end must come after the start.");
      return;
    }
    const translations: AnnouncementInput["translations"] = {};
    for (const code of ready) {
      const item = draft.translations[code];
      translations[code] = { title: item.title.trim(), body: item.body.trim() };
    }
    const body: AnnouncementInput = {
      kind: draft.kind,
      translations,
      defaultLanguage,
      schoolCode: draft.schoolCode.trim(),
      linkUrl: draft.linkUrl.trim(),
      linkLabel: draft.linkLabel.trim(),
      dismissible: draft.dismissible,
      active: editing ? editing.active : true,
      startsAt,
      endsAt,
    };
    const ok = editing
      ? await run("save", () => api("/api/content", { body: { action: "update", id: editing.id, announcement: body } }), "Saved. Apps update within five minutes.")
      : await run("save", () => api("/api/content", { body: { action: "create", announcement: body } }), startsAt && new Date(startsAt) > new Date() ? "Scheduled." : "Pushed. Apps show it within five minutes.");
    if (ok) reset();
  }

  return (
    <div className="grid gap-6 xl:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
      <Panel
        title={editing ? "Edit announcement" : "Push an announcement"}
        description="Appears as a bar at the top of the app for everyone signed in. Each computer shows the language closest to its own, falling back to the default."
        actions={editing ? <Button tone="quiet" onClick={reset}>New instead</Button> : null}
      >
        <form onSubmit={submit} className="space-y-4">
          <div>
            <span className="mb-1.5 block text-[12px] font-medium text-ink-soft">Languages</span>
            <div className="flex flex-wrap items-center gap-1.5">
              {draft.languages.map((code) => {
                const has = ready.includes(code);
                return (
                  <span
                    key={code}
                    className={`group inline-flex items-center rounded-[9px] ring-1 transition-colors ${
                      tab === code ? "bg-brand text-white ring-brand" : "bg-surface-alt text-ink-soft ring-line hover:text-ink"
                    }`}
                  >
                    <button type="button" onClick={() => setTab(code)} className="flex items-center gap-1.5 py-1.5 pl-3 pr-1.5 text-[13px] font-medium">
                      <span className={`size-1.5 rounded-full ${has ? (tab === code ? "bg-white" : "bg-success") : "bg-ink-faint/50"}`} aria-hidden />
                      {languageName(code)}
                      <span className="text-[11px] opacity-70">{code}</span>
                    </button>
                    {draft.languages.length > 1 ? (
                      <button
                        type="button"
                        onClick={() => removeLanguage(code)}
                        aria-label={`Remove ${languageName(code)}`}
                        className="mr-1 rounded p-0.5 opacity-60 hover:opacity-100"
                      >
                        <X className="size-3" aria-hidden />
                      </button>
                    ) : null}
                  </span>
                );
              })}
              {PRESET_LANGUAGES.filter((item) => !draft.languages.includes(item.code)).map((item) => (
                <button
                  key={item.code}
                  type="button"
                  onClick={() => addLanguage(item.code)}
                  className="inline-flex items-center gap-1 rounded-[9px] border border-dashed border-line px-2.5 py-1.5 text-[12.5px] text-ink-soft hover:border-primary hover:text-ink"
                >
                  <Plus className="size-3" aria-hidden /> {item.name}
                </button>
              ))}
              <span className="inline-flex items-center gap-1">
                <Input
                  value={custom}
                  onChange={(event) => setCustom(event.target.value)}
                  onKeyDown={(event) => {
                    if (event.key === "Enter") {
                      event.preventDefault();
                      addLanguage(custom);
                    }
                  }}
                  placeholder="Other: de, pt…"
                  className="!min-h-[34px] w-[130px] text-[13px]"
                  aria-label="Other language code"
                />
                {custom ? (
                  <Button type="button" tone="quiet" className="!min-h-[34px] !px-2" onClick={() => addLanguage(custom)}>
                    Add
                  </Button>
                ) : null}
              </span>
            </div>
          </div>

          <div dir={isRtl(tab) ? "rtl" : "ltr"} className="space-y-3 rounded-[12px] bg-surface-alt/50 p-3 ring-1 ring-line">
            <Field label={`Title · ${languageName(tab)}`} hint={`${text.title.length}/${TITLE_MAX}`}>
              <Input
                value={text.title}
                maxLength={TITLE_MAX}
                lang={tab}
                onChange={(event) => writeText("title", event.target.value)}
                placeholder={tab === "rw" ? "Ivugurura rishya rirahari" : tab === "fr" ? "Nouvelle mise à jour disponible" : "New update available"}
              />
            </Field>
            <Field label={`Message · ${languageName(tab)}`} hint={`${text.body.length}/${BODY_MAX}`}>
              <Textarea
                value={text.body}
                maxLength={BODY_MAX}
                lang={tab}
                rows={3}
                onChange={(event) => writeText("body", event.target.value)}
                placeholder="What changed and what schools should do."
              />
            </Field>
          </div>

          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Kind">
              <Select value={draft.kind} onChange={(event) => patch({ kind: event.target.value as AnnouncementKind })}>
                {(Object.keys(KIND_STYLE) as AnnouncementKind[]).map((kind) => (
                  <option key={kind} value={kind}>
                    {KIND_STYLE[kind].label}
                  </option>
                ))}
              </Select>
            </Field>
            <Field label="Default language" hint="Shown where no better match is written.">
              <Select
                value={defaultLanguage}
                disabled={ready.length === 0}
                onChange={(event) => patch({ defaultLanguage: event.target.value })}
              >
                {(ready.length ? ready : [defaultLanguage]).map((code) => (
                  <option key={code} value={code}>
                    {languageName(code)} ({code})
                  </option>
                ))}
              </Select>
            </Field>
            <Field label="School" hint="Leave blank to show every school.">
              <Input
                value={draft.schoolCode}
                maxLength={64}
                onChange={(event) => patch({ schoolCode: event.target.value })}
                placeholder="All schools"
              />
            </Field>
            <Field label="Close button">
              <Select
                value={draft.dismissible ? "yes" : "no"}
                onChange={(event) => patch({ dismissible: event.target.value === "yes" })}
              >
                <option value="yes">People can close it</option>
                <option value="no">Always shown until it ends</option>
              </Select>
            </Field>
            <Field label="Link (optional)">
              <Input
                value={draft.linkUrl}
                type="url"
                onChange={(event) => patch({ linkUrl: event.target.value })}
                placeholder="https://kontaa.kaascan.com/whats-new"
              />
            </Field>
            <Field label="Link text">
              <Input
                value={draft.linkLabel}
                maxLength={40}
                disabled={!draft.linkUrl.trim()}
                onChange={(event) => patch({ linkLabel: event.target.value })}
                placeholder="Learn more"
              />
            </Field>
            <Field label="Starts" hint="Blank: straight away.">
              <Input type="datetime-local" value={draft.startsAt} onChange={(event) => patch({ startsAt: event.target.value })} />
            </Field>
            <Field label="Ends" hint="Blank: until you pause or delete it.">
              <Input type="datetime-local" value={draft.endsAt} onChange={(event) => patch({ endsAt: event.target.value })} />
            </Field>
          </div>

          {error ? <Notice tone="error">{error}</Notice> : null}
          {done ? <Notice tone="ok">{done}</Notice> : null}

          <div className="flex flex-wrap gap-2">
            <Button tone="primary" type="submit" disabled={!!busy || ready.length === 0}>
              <Megaphone className="size-4" aria-hidden />
              {busy === "save" ? "Saving…" : editing ? "Save changes" : draft.startsAt ? "Schedule" : "Push now"}
            </Button>
            {editing ? (
              <Button type="button" tone="quiet" onClick={reset}>
                Cancel
              </Button>
            ) : null}
          </div>
        </form>
      </Panel>

      <div className="space-y-6">
        <Panel title="Preview" description={`How it looks in the app, in ${languageName(tab)}.`}>
          <BannerPreview draft={draft} language={tab} />
        </Panel>

        <Panel title="Announcements" description="Newest first. Paused and ended ones stay here until you delete them.">
          {announcements.length === 0 ? (
            <Empty>Nothing pushed yet.</Empty>
          ) : (
            <ul className="space-y-2.5">
              {announcements.map((item) => (
                <AnnouncementRow
                  key={item.id}
                  item={item}
                  busy={!!busy}
                  editing={editing?.id === item.id}
                  onEdit={() => startEdit(item)}
                  onToggle={() =>
                    run(
                      `toggle-${item.id}`,
                      () => api("/api/content", { body: { action: "update", id: item.id, announcement: { active: !item.active } } }),
                      item.active ? "Paused. Apps hide it within five minutes." : "Resumed.",
                    )
                  }
                  onDelete={() => {
                    if (!window.confirm("Delete this announcement for good?")) return;
                    void run(`delete-${item.id}`, () => api("/api/content", { body: { action: "delete", id: item.id } }), "Deleted.").then(
                      (ok) => {
                        if (ok && editing?.id === item.id) reset();
                      },
                    );
                  }}
                />
              ))}
            </ul>
          )}
        </Panel>
      </div>
    </div>
  );
}

function BannerPreview({ draft, language }: { draft: Draft; language: string }) {
  const style = KIND_STYLE[draft.kind];
  const Icon = style.icon;
  const text = draft.translations[language] ?? { title: "", body: "" };
  const empty = !text.title.trim() && !text.body.trim();
  return (
    <div className="overflow-hidden rounded-[12px] bg-white ring-1 ring-[#E3E8DF]">
      <div
        dir={isRtl(language) ? "rtl" : "ltr"}
        lang={language}
        className={`flex items-start gap-3 px-4 py-2.5 ring-1 ring-inset ${style.bar}`}
      >
        <Icon className={`mt-0.5 size-4 shrink-0 ${style.accent}`} aria-hidden />
        <p className="min-w-0 flex-1 text-[13px] leading-snug">
          {empty ? (
            <span className="opacity-50">Your announcement appears here.</span>
          ) : (
            <>
              {text.title.trim() ? <strong className="font-semibold">{text.title.trim()}</strong> : null}
              {text.title.trim() && text.body.trim() ? " " : null}
              {text.body.trim()}
            </>
          )}
        </p>
        {draft.linkUrl.trim() ? (
          <span className={`shrink-0 text-[12.5px] font-semibold underline-offset-2 hover:underline ${style.accent}`}>
            {draft.linkLabel.trim() || "Learn more"}
          </span>
        ) : null}
        {draft.dismissible ? <X className="mt-0.5 size-4 shrink-0 opacity-60" aria-hidden /> : null}
      </div>
      <div className="space-y-2 p-4" aria-hidden>
        <div className="h-2.5 w-1/3 rounded bg-[#EEF1EC]" />
        <div className="h-2.5 w-2/3 rounded bg-[#F4F6F2]" />
        <div className="h-2.5 w-1/2 rounded bg-[#F4F6F2]" />
      </div>
    </div>
  );
}

function AnnouncementRow({
  item,
  busy,
  editing,
  onEdit,
  onToggle,
  onDelete,
}: {
  item: Announcement;
  busy: boolean;
  editing: boolean;
  onEdit: () => void;
  onToggle: () => void;
  onDelete: () => void;
}) {
  const style = KIND_STYLE[item.kind];
  const Icon = style.icon;
  const languages = Object.keys(item.translations);
  const main = item.translations[item.defaultLanguage] ?? item.translations[languages[0]] ?? { title: "", body: "" };
  return (
    <li className={`rounded-[12px] bg-surface-alt/50 p-3 ring-1 ${editing ? "ring-primary" : "ring-line"}`}>
      <div className="flex items-start gap-3">
        <Icon className={`mt-0.5 size-4 shrink-0 ${style.accent}`} aria-hidden />
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <p className="truncate text-[13.5px] font-semibold text-ink" dir={isRtl(item.defaultLanguage) ? "rtl" : "ltr"}>
              {main.title || main.body.slice(0, 60) || "(untitled)"}
            </p>
            <Pill tone={STATE_TONE[item.state]}>{item.state}</Pill>
          </div>
          {main.title && main.body ? (
            <p className="mt-0.5 line-clamp-2 text-[12.5px] text-ink-soft" dir={isRtl(item.defaultLanguage) ? "rtl" : "ltr"}>
              {main.body}
            </p>
          ) : null}
          <div className="mt-2 flex flex-wrap items-center gap-1.5 text-[11.5px] text-ink-faint">
            {languages.map((code) => (
              <span
                key={code}
                className={`rounded px-1.5 py-0.5 ring-1 ${code === item.defaultLanguage ? "text-ink-soft ring-line-strong" : "ring-line"}`}
                title={languageName(code)}
              >
                {code}
              </span>
            ))}
            <span>· {item.schoolCode ? `school ${item.schoolCode}` : "all schools"}</span>
            {item.startsAt ? <span>· from {when(item.startsAt)}</span> : null}
            {item.endsAt ? <span>· until {when(item.endsAt)}</span> : null}
            {!item.dismissible ? <span>· cannot be closed</span> : null}
          </div>
        </div>
      </div>
      <div className="mt-2.5 flex flex-wrap justify-end gap-1.5">
        <Button tone="quiet" className="!min-h-[32px] !px-3 text-[13px]" disabled={busy} onClick={onEdit}>
          Edit
        </Button>
        {item.state !== "ended" || !item.active ? (
          <Button tone="default" className="!min-h-[32px] !px-3 text-[13px]" disabled={busy} onClick={onToggle}>
            {item.active ? "Pause" : "Resume"}
          </Button>
        ) : null}
        <Button tone="danger" className="!min-h-[32px] !px-3 text-[13px]" disabled={busy} onClick={onDelete}>
          Delete
        </Button>
      </div>
    </li>
  );
}
