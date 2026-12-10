"use client";

import { MessageSquareHeart, Monitor, Plus, Send, Star, UserRound, X } from "lucide-react";
import { useCallback, useEffect, useState, type FormEvent } from "react";

import { Button, Empty, Field, Input, Notice, Panel, Pill, Select, Textarea } from "@/components/ui";
import { api, ApiError } from "@/lib/api-client";
import type {
  AppContentOverview,
  DirectFeedbackMessage,
  FeedbackRecipient,
  Survey,
  SurveyInput,
  SurveyKind,
  SurveyResults,
} from "@/lib/content/server";

const PRESETS: { code: string; name: string }[] = [
  { code: "en", name: "English" },
  { code: "rw", name: "Kinyarwanda" },
  { code: "fr", name: "Français" },
  { code: "sw", name: "Kiswahili" },
];
const LANGUAGE_CODE = /^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$/;
const RTL = new Set(["ar", "he", "fa", "ur", "ps", "yi", "dv", "ckb"]);

const KINDS: Record<SurveyKind, { label: string; hint: string }> = {
  rating: { label: "Star rating (1–5)", hint: "Quick score: how do they feel about it?" },
  choice: { label: "Multiple choice", hint: "Pick one of your options." },
  yesno: { label: "Yes or no", hint: "Would they want this proposal?" },
  text: { label: "Written answer", hint: "Open question; they type the answer." },
};

const STATE_TONE: Record<Survey["state"], "active" | "pending" | "neutral" | "revoked"> = {
  live: "active",
  scheduled: "pending",
  paused: "neutral",
  ended: "revoked",
};

function languageName(code: string): string {
  const preset = PRESETS.find((item) => item.code === code);
  if (preset) return preset.name;
  try {
    return new Intl.DisplayNames(["en"], { type: "language" }).of(code) ?? code;
  } catch {
    return code;
  }
}

const dir = (code: string) => (RTL.has(code.split("-")[0]) ? "rtl" : "ltr");

function toLocalInput(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function fromLocalInput(value: string): string | null {
  if (!value) return null;
  const d = new Date(value);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

function when(iso: string | null): string {
  return iso ? new Date(iso).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }) : "";
}

function message(cause: unknown): string {
  return cause instanceof ApiError || cause instanceof Error ? cause.message : "Something went wrong.";
}

interface Draft {
  kind: SurveyKind;
  languages: string[];
  texts: Record<string, { title: string; body: string; options: string[] }>;
  defaultLanguage: string;
  schoolCode: string;
  targetUserId: string;
  allowComment: boolean;
  startsAt: string;
  endsAt: string;
}

const emptyText = () => ({ title: "", body: "", options: ["", ""] });

function emptyDraft(): Draft {
  return {
    kind: "rating",
    languages: ["en", "rw", "fr"],
    texts: {},
    defaultLanguage: "en",
    schoolCode: "",
    targetUserId: "",
    allowComment: true,
    startsAt: "",
    endsAt: "",
  };
}

function draftOf(survey: Survey): Draft {
  const languages = Object.keys(survey.translations);
  return {
    kind: survey.kind,
    languages,
    texts: Object.fromEntries(
      languages.map((code) => {
        const t = survey.translations[code];
        return [code, { title: t.title, body: t.body, options: t.options?.length ? [...t.options] : ["", ""] }];
      }),
    ),
    defaultLanguage: survey.defaultLanguage,
    schoolCode: survey.schoolCode,
    targetUserId: survey.targetUserId,
    allowComment: survey.allowComment,
    startsAt: toLocalInput(survey.startsAt),
    endsAt: toLocalInput(survey.endsAt),
  };
}

const written = (d: Draft) =>
  d.languages.filter((code) => {
    const t = d.texts[code];
    return !!t && (t.title.trim() !== "" || t.body.trim() !== "");
  });

export function FeedbackConsole({
  initial,
  initialMessages,
  initialTarget,
}: {
  initial: Survey[];
  initialMessages: DirectFeedbackMessage[];
  initialTarget?: { school: string; person?: string };
}) {
  const [list, setList] = useState(initial);
  const [messages, setMessages] = useState(initialMessages);
  const [draft, setDraft] = useState<Draft>(() => {
    const base = emptyDraft();
    if (!initialTarget?.school) return base;
    return {
      ...base,
      schoolCode: initialTarget.school,
      targetUserId: initialTarget.person ?? "",
    };
  });
  const [editing, setEditing] = useState<Survey | null>(null);
  const [tab, setTab] = useState("en");
  const [custom, setCustom] = useState("");
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [done, setDone] = useState("");
  const [viewing, setViewing] = useState<string | null>(null);
  const [recipientResult, setRecipientResult] = useState<{
    school: string;
    recipients?: FeedbackRecipient[];
    error?: string;
  } | null>(null);

  const refresh = useCallback(async () => {
    const overview = await api<AppContentOverview>("/api/content");
    setList(overview.surveys ?? []);
    setMessages(overview.feedbackMessages ?? []);
  }, []);

  useEffect(() => {
    const school = draft.schoolCode.trim();
    let cancelled = false;
    let inFlight = false;
    if (!school) return;
    const refreshRecipients = async () => {
      if (inFlight) return;
      inFlight = true;
      try {
        const { recipients: rows } = await api<{ recipients: FeedbackRecipient[] }>(
          `/api/content?recipients=${encodeURIComponent(school)}`,
        );
        if (!cancelled) setRecipientResult({ school, recipients: rows });
      } catch (cause) {
        if (!cancelled) setRecipientResult({ school, error: message(cause) });
      } finally {
        inFlight = false;
      }
    };
    void refreshRecipients();
    const timer = window.setInterval(() => void refreshRecipients(), 8000);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
    };
  }, [draft.schoolCode]);

  const currentRecipientResult =
    recipientResult?.school === draft.schoolCode.trim() ? recipientResult : null;
  const recipients = currentRecipientResult?.recipients ?? [];
  const recipientsBusy = !!draft.schoolCode.trim() && !currentRecipientResult;
  const recipientsError = currentRecipientResult?.error ?? "";

  const ready = written(draft);
  const defaultLanguage = ready.includes(draft.defaultLanguage) ? draft.defaultLanguage : ready[0] ?? "en";
  const text = draft.texts[tab] ?? emptyText();

  const patch = (next: Partial<Draft>) => setDraft((d) => ({ ...d, ...next }));
  const writeText = (next: Partial<{ title: string; body: string; options: string[] }>) =>
    setDraft((d) => ({ ...d, texts: { ...d.texts, [tab]: { ...(d.texts[tab] ?? emptyText()), ...next } } }));

  function addLanguage(code: string) {
    const clean = code.trim();
    if (!LANGUAGE_CODE.test(clean)) return setError("Use a language code such as de, pt or lg.");
    setError("");
    if (!draft.languages.includes(clean)) {
      if (draft.languages.length >= 12) return setError("Up to 12 languages.");
      patch({ languages: [...draft.languages, clean] });
    }
    setTab(clean);
    setCustom("");
  }

  function removeLanguage(code: string) {
    const languages = draft.languages.filter((c) => c !== code);
    const texts = { ...draft.texts };
    delete texts[code];
    patch({ languages, texts });
    if (tab === code) setTab(languages[0] ?? "en");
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
      await refresh();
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
    if (!ready.length) return setError("Write the question in at least one language.");
    const translations: SurveyInput["translations"] = {};
    for (const code of ready) {
      const t = draft.texts[code];
      translations[code] = {
        title: t.title.trim(),
        body: t.body.trim(),
        ...(draft.kind === "choice" ? { options: t.options.map((o) => o.trim()) } : {}),
      };
    }
    if (draft.kind === "choice" && (translations[defaultLanguage].options ?? []).filter(Boolean).length < 2) {
      return setError(`Give at least two options in ${languageName(defaultLanguage)}.`);
    }
    const startsAt = fromLocalInput(draft.startsAt);
    const endsAt = fromLocalInput(draft.endsAt);
    if (startsAt && endsAt && endsAt <= startsAt) return setError("The end must come after the start.");
    const survey: SurveyInput = {
      kind: draft.kind,
      translations,
      defaultLanguage,
      schoolCode: draft.schoolCode.trim(),
      targetUserId: draft.targetUserId,
      allowComment: draft.allowComment,
      active: editing ? editing.active : true,
      startsAt,
      endsAt,
    };
    const ok = editing
      ? await run("save", () => api("/api/content", { body: { action: "survey-update", id: editing.id, survey } }), "Saved.")
      : await run(
          "save",
          () => api("/api/content", { body: { action: "survey-create", survey } }),
          startsAt && new Date(startsAt) > new Date()
            ? "Scheduled."
            : "Sent. Signed-in computers show the popup within about 8 seconds.",
        );
    if (ok) reset();
  }

  return (
    <div className="space-y-6">
      <div className="grid gap-6 xl:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
        <Panel
          title={editing ? "Edit feedback request" : "Ask for feedback"}
          description={
            draft.targetUserId
              ? "A private popup for the selected person. Only that account can receive and answer it."
              : "A popup in the app for everyone signed in (or one school). Each person answers once per round; “Not now” asks them again the next day."
          }
          actions={editing ? <Button tone="quiet" onClick={reset}>New instead</Button> : null}
        >
          <form onSubmit={submit} className="space-y-4">
            <section className="space-y-3 rounded-[14px] bg-surface-alt/60 p-4 ring-1 ring-line">
              <div>
                <h3 className="text-[13px] font-semibold text-ink">Who should receive it?</h3>
                <p className="mt-1 text-[12px] text-ink-soft">
                  Enter a school code below to see staff. Green means their app is open now;
                  gray means offline — they get the popup when they next open the app.
                </p>
              </div>
              <div className="flex flex-wrap gap-2">
                <button
                  type="button"
                  aria-pressed={!draft.targetUserId}
                  onClick={() => patch({ targetUserId: "" })}
                  className={`rounded-full px-3 py-1.5 text-[12px] font-medium ring-1 ${
                    !draft.targetUserId
                      ? "bg-primary text-white ring-primary"
                      : "bg-surface text-ink-soft ring-line hover:text-ink"
                  }`}
                >
                  Everyone in scope
                </button>
                {recipients.map((recipient) => {
                  const selected = draft.targetUserId === recipient.id;
                  const active = recipient.active;
                  return (
                    <button
                      key={recipient.id}
                      type="button"
                      aria-pressed={selected}
                      onClick={() => patch({ targetUserId: recipient.id })}
                      className={`flex items-center gap-2 rounded-full py-1.5 pl-1.5 pr-3 text-left ring-1 transition-colors ${
                        selected
                          ? "bg-primary/10 text-primary ring-primary"
                          : "bg-surface text-ink ring-line hover:ring-primary"
                      }`}
                    >
                      <span className="relative grid size-8 shrink-0 place-items-center rounded-full bg-white ring-1 ring-line">
                        <UserRound
                          className={`absolute top-0.5 size-4 ${active ? "text-primary" : "text-ink-faint"}`}
                          aria-hidden
                        />
                        <Monitor
                          className={`absolute bottom-0.5 size-4 ${active ? "text-success" : "text-ink-faint"}`}
                          aria-hidden
                        />
                        <span
                          className={`absolute right-0 top-0 size-2.5 rounded-full ring-2 ring-white ${
                            active ? "bg-success" : "bg-ink-faint"
                          }`}
                          aria-hidden
                        />
                      </span>
                      <span className="min-w-0">
                        <span className="block truncate text-[12px] font-semibold">{recipient.name}</span>
                        <span className="block truncate text-[10.5px] text-ink-faint">
                          {active ? "Active now" : "Offline · queued"}
                        </span>
                      </span>
                    </button>
                  );
                })}
              </div>
              {!draft.schoolCode.trim() ? (
                <p className="text-[12px] text-ink-faint">Leave no person selected to ask everyone.</p>
              ) : recipientsBusy ? (
                <p className="text-[12px] text-ink-faint">Checking who is online…</p>
              ) : recipientsError ? (
                <Notice tone="error">{recipientsError}</Notice>
              ) : recipients.length === 0 ? (
                <p className="text-[12px] text-ink-faint">No active staff accounts found for this school.</p>
              ) : null}
            </section>

            <Field label="Question type" hint={KINDS[draft.kind].hint}>
              <Select
                value={draft.kind}
                disabled={!!editing && editing.answers > 0}
                onChange={(event) => patch({ kind: event.target.value as SurveyKind })}
              >
                {(Object.keys(KINDS) as SurveyKind[]).map((kind) => (
                  <option key={kind} value={kind}>
                    {KINDS[kind].label}
                  </option>
                ))}
              </Select>
            </Field>

            <div>
              <span className="mb-1.5 block text-[12px] font-medium text-ink-soft">Languages</span>
              <div className="flex flex-wrap items-center gap-1.5">
                {draft.languages.map((code) => (
                  <span
                    key={code}
                    className={`inline-flex items-center rounded-[9px] ring-1 ${
                      tab === code ? "bg-brand text-white ring-brand" : "bg-surface-alt text-ink-soft ring-line hover:text-ink"
                    }`}
                  >
                    <button type="button" onClick={() => setTab(code)} className="flex items-center gap-1.5 py-1.5 pl-3 pr-1.5 text-[13px] font-medium">
                      <span
                        className={`size-1.5 rounded-full ${ready.includes(code) ? (tab === code ? "bg-white" : "bg-success") : "bg-ink-faint/50"}`}
                        aria-hidden
                      />
                      {languageName(code)}
                    </button>
                    {draft.languages.length > 1 ? (
                      <button type="button" onClick={() => removeLanguage(code)} aria-label={`Remove ${languageName(code)}`} className="mr-1 rounded p-0.5 opacity-60 hover:opacity-100">
                        <X className="size-3" aria-hidden />
                      </button>
                    ) : null}
                  </span>
                ))}
                {PRESETS.filter((p) => !draft.languages.includes(p.code)).map((p) => (
                  <button
                    key={p.code}
                    type="button"
                    onClick={() => addLanguage(p.code)}
                    className="inline-flex items-center gap-1 rounded-[9px] border border-dashed border-line px-2.5 py-1.5 text-[12.5px] text-ink-soft hover:border-primary hover:text-ink"
                  >
                    <Plus className="size-3" aria-hidden /> {p.name}
                  </button>
                ))}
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
                  className="!min-h-[34px] w-[120px] text-[13px]"
                  aria-label="Other language code"
                />
              </div>
            </div>

            <div dir={dir(tab)} className="space-y-3 rounded-[12px] bg-surface-alt/50 p-3 ring-1 ring-line">
              <Field label={`Question · ${languageName(tab)}`}>
                <Input
                  value={text.title}
                  maxLength={140}
                  lang={tab}
                  onChange={(event) => writeText({ title: event.target.value })}
                  placeholder={draft.kind === "yesno" ? "Would you like a mobile app for stock counts?" : "How useful is Kontaa for your school?"}
                />
              </Field>
              <Field label={`Explanation (optional) · ${languageName(tab)}`}>
                <Textarea
                  value={text.body}
                  maxLength={800}
                  rows={3}
                  lang={tab}
                  onChange={(event) => writeText({ body: event.target.value })}
                  placeholder="Describe your proposal so people know what they are answering."
                />
              </Field>
              {draft.kind === "choice" ? (
                <div className="space-y-2">
                  <span className="block text-[12px] font-medium text-ink-soft">
                    Options · {languageName(tab)}
                    {tab !== defaultLanguage ? ` (blank ones use ${languageName(defaultLanguage)})` : ""}
                  </span>
                  {text.options.map((option, index) => (
                    <div key={index} className="flex items-center gap-2">
                      <Input
                        value={option}
                        maxLength={80}
                        lang={tab}
                        onChange={(event) => {
                          const options = [...text.options];
                          options[index] = event.target.value;
                          writeText({ options });
                        }}
                        placeholder={`Option ${index + 1}`}
                      />
                      {text.options.length > 2 ? (
                        <Button type="button" tone="quiet" className="!px-2" onClick={() => writeText({ options: text.options.filter((_, i) => i !== index) })} aria-label="Remove option">
                          <X className="size-4" aria-hidden />
                        </Button>
                      ) : null}
                    </div>
                  ))}
                  {text.options.length < 8 ? (
                    <Button type="button" tone="quiet" className="!min-h-[32px] text-[13px]" onClick={() => writeText({ options: [...text.options, ""] })}>
                      <Plus className="size-3.5" aria-hidden /> Add option
                    </Button>
                  ) : null}
                </div>
              ) : null}
            </div>

            <div className="grid gap-4 sm:grid-cols-2">
              <Field label="Default language" hint="Shown where no better match is written.">
                <Select value={defaultLanguage} disabled={!ready.length} onChange={(event) => patch({ defaultLanguage: event.target.value })}>
                  {(ready.length ? ready : [defaultLanguage]).map((code) => (
                    <option key={code} value={code}>
                      {languageName(code)} ({code})
                    </option>
                  ))}
                </Select>
              </Field>
              <Field label="School" hint="Blank: every school. Required to choose one person.">
                <Input
                  value={draft.schoolCode}
                  maxLength={64}
                  onChange={(event) => patch({ schoolCode: event.target.value, targetUserId: "" })}
                  placeholder="All schools"
                />
              </Field>
              <Field label="Comment box">
                <Select
                  value={draft.allowComment || draft.kind === "text" ? "yes" : "no"}
                  disabled={draft.kind === "text"}
                  onChange={(event) => patch({ allowComment: event.target.value === "yes" })}
                >
                  <option value="yes">Let them add a comment</option>
                  <option value="no">Answer only</option>
                </Select>
              </Field>
              <div />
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
              <Button tone="primary" type="submit" disabled={!!busy || !ready.length}>
                <Send className="size-4" aria-hidden />
                {busy === "save" ? "Saving…" : editing ? "Save changes" : draft.startsAt ? "Schedule popup" : "Show popup now"}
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
          <Panel title="Preview" description={`The popup as it appears in the app, in ${languageName(tab)}.`}>
            <PopupPreview draft={draft} language={tab} />
          </Panel>

          <Panel title="Feedback requests" description="Newest first. Answers count the current round.">
            {list.length === 0 ? (
              <Empty>No feedback requests yet.</Empty>
            ) : (
              <ul className="space-y-2.5">
                {list.map((survey) => {
                  const main = survey.translations[survey.defaultLanguage] ?? Object.values(survey.translations)[0];
                  return (
                    <li key={survey.id} className={`rounded-[12px] bg-surface-alt/50 p-3 ring-1 ${editing?.id === survey.id ? "ring-primary" : "ring-line"}`}>
                      <div className="flex flex-wrap items-center gap-2">
                        <p className="min-w-0 flex-1 truncate text-[13.5px] font-semibold text-ink" dir={dir(survey.defaultLanguage)}>
                          {main?.title || main?.body.slice(0, 70) || "(untitled)"}
                        </p>
                        <Pill tone={STATE_TONE[survey.state]}>{survey.state}</Pill>
                      </div>
                      <p className="mt-1 text-[12px] text-ink-faint">
                        {KINDS[survey.kind].label} · {Object.keys(survey.translations).join(", ")} ·{" "}
                        {survey.schoolCode ? `school ${survey.schoolCode}` : "all schools"} · round {survey.round} ·{" "}
                        <strong className="text-ink-soft">
                          {survey.answers} answer{survey.answers === 1 ? "" : "s"}
                        </strong>
                        {survey.endsAt ? ` · until ${when(survey.endsAt)}` : ""}
                      </p>
                      <div className="mt-2.5 flex flex-wrap justify-end gap-1.5">
                        <Button tone="primary" className="!min-h-[32px] !px-3 text-[13px]" onClick={() => setViewing(survey.id)}>
                          Results
                        </Button>
                        <Button
                          tone="quiet"
                          className="!min-h-[32px] !px-3 text-[13px]"
                          disabled={!!busy}
                          onClick={() => {
                            setEditing(survey);
                            const next = draftOf(survey);
                            setDraft(next);
                            setTab(next.defaultLanguage);
                            window.scrollTo({ top: 0, behavior: "smooth" });
                          }}
                        >
                          Edit
                        </Button>
                        <Button
                          className="!min-h-[32px] !px-3 text-[13px]"
                          disabled={!!busy}
                          onClick={() =>
                            run(
                              "toggle",
                              () => api("/api/content", { body: { action: "survey-update", id: survey.id, survey: { active: !survey.active } } }),
                              survey.active ? "Paused: no new popups." : "Resumed.",
                            )
                          }
                        >
                          {survey.active ? "Pause" : "Resume"}
                        </Button>
                        <Button
                          className="!min-h-[32px] !px-3 text-[13px]"
                          disabled={!!busy}
                          onClick={() => {
                            if (!window.confirm("Ask everyone again, including people who already answered? Earlier answers are kept under the previous round.")) return;
                            void run("again", () => api("/api/content", { body: { action: "survey-ask-again", id: survey.id } }), "Asked again: a new round has started.");
                          }}
                        >
                          Ask again
                        </Button>
                        <Button
                          tone="danger"
                          className="!min-h-[32px] !px-3 text-[13px]"
                          disabled={!!busy}
                          onClick={() => {
                            if (!window.confirm("Delete this feedback request and all its answers?")) return;
                            void run("delete", () => api("/api/content", { body: { action: "survey-delete", id: survey.id } }), "Deleted.").then((ok) => {
                              if (ok && viewing === survey.id) setViewing(null);
                              if (ok && editing?.id === survey.id) reset();
                            });
                          }}
                        >
                          Delete
                        </Button>
                      </div>
                    </li>
                  );
                })}
              </ul>
            )}
          </Panel>
          <Panel
            title="Direct feedback"
            description="Messages people send from Support in the app, without a popup."
          >
            {messages.length === 0 ? (
              <Empty>No direct feedback yet.</Empty>
            ) : (
              <ul className="max-h-[560px] space-y-2.5 overflow-auto">
                {messages.map((item) => (
                  <li
                    key={item.id}
                    className="rounded-[12px] bg-surface-alt/50 p-3 ring-1 ring-line"
                  >
                    <p className="whitespace-pre-wrap text-[13px] text-ink">
                      {item.message}
                    </p>
                    <p className="mt-2 text-[11px] text-ink-faint">
                      {item.userName || item.userEmail || "App user"} ·{" "}
                      {item.schoolCode || "School not set"} · {when(item.createdAt)}
                    </p>
                  </li>
                ))}
              </ul>
            )}
          </Panel>
        </div>
      </div>

      {viewing ? <ResultsPanel id={viewing} onClose={() => setViewing(null)} /> : null}
    </div>
  );
}

function PopupPreview({ draft, language }: { draft: Draft; language: string }) {
  const t = draft.texts[language] ?? emptyText();
  const fallback = draft.texts[draft.defaultLanguage]?.options ?? [];
  const options = t.options.map((o, i) => o.trim() || fallback[i]?.trim() || `Option ${i + 1}`);
  const comment = draft.allowComment || draft.kind === "text";
  return (
    <div className="rounded-[14px] bg-[#EEF1EC] p-5">
      <div dir={dir(language)} lang={language} className="mx-auto max-w-[400px] rounded-[16px] bg-white p-5 text-[#1C2A1A] shadow-lg">
        <div className="flex items-center gap-3">
          <span className="flex size-9 items-center justify-center rounded-[10px] bg-[#72BA1D]/15">
            <MessageSquareHeart className="size-5 text-[#72BA1D]" aria-hidden />
          </span>
          <p className="text-[15px] font-bold leading-snug">{t.title || "Your feedback"}</p>
        </div>
        {t.body ? <p className="mt-3 text-[13px] text-[#55624F]">{t.body}</p> : null}
        <div className="mt-4">
          {draft.kind === "rating" ? (
            <div className="flex justify-center gap-1.5">
              {[1, 2, 3, 4, 5].map((n) => (
                <Star key={n} className={`size-7 ${n <= 4 ? "fill-[#F9A825] text-[#F9A825]" : "text-[#C9CFC5]"}`} aria-hidden />
              ))}
            </div>
          ) : draft.kind === "yesno" ? (
            <div className="grid grid-cols-2 gap-2">
              <span className="rounded-full bg-[#0D00FF] py-2 text-center text-[13px] font-semibold text-white">Yes</span>
              <span className="rounded-full py-2 text-center text-[13px] font-semibold text-[#0D00FF] ring-1 ring-[#C9CFC5]">No</span>
            </div>
          ) : draft.kind === "choice" ? (
            <div className="space-y-1.5">
              {options.map((o, i) => (
                <span key={i} className={`block rounded-[8px] px-3 py-1.5 text-[13px] ring-1 ${i === 0 ? "bg-[#E8E6FF] ring-[#0D00FF]/40" : "ring-[#D5DDD0]"}`}>
                  {o}
                </span>
              ))}
            </div>
          ) : null}
        </div>
        {comment ? (
          <div className="mt-3 rounded-[6px] px-3 py-2 text-[12.5px] text-[#9AA596] ring-1 ring-[#C9CFC5]">
            {draft.kind === "text" ? "Your answer" : "Anything to add? (optional)"}
          </div>
        ) : null}
        <div className="mt-4 flex justify-end gap-3 text-[13px] font-semibold">
          <span className="px-2 py-1.5 text-[#0D00FF]">Not now</span>
          <span className="rounded-full bg-[#0D00FF] px-4 py-1.5 text-white">Send</span>
        </div>
      </div>
    </div>
  );
}

function ResultsPanel({ id, onClose }: { id: string; onClose: () => void }) {
  const [round, setRound] = useState<number | undefined>(undefined);
  const [data, setData] = useState<SurveyResults | null>(null);
  const [error, setError] = useState("");

  useEffect(() => {
    let live = true;
    const load = () =>
      api<SurveyResults>(`/api/content?results=${id}${round ? `&round=${round}` : ""}`)
        .then((next) => live && (setData(next), setError("")))
        .catch((cause) => live && setError(message(cause)));
    void load();
    // Answers arrive while the panel is open.
    const timer = window.setInterval(load, 15000);
    return () => {
      live = false;
      window.clearInterval(timer);
    };
  }, [id, round]);

  const survey = data?.survey;
  const main = survey ? survey.translations[survey.defaultLanguage] ?? Object.values(survey.translations)[0] : null;
  const labels =
    survey?.kind === "rating"
      ? ["1 ★", "2 ★", "3 ★", "4 ★", "5 ★"]
      : survey?.kind === "yesno"
        ? ["Yes", "No"]
        : survey?.kind === "choice"
          ? main?.options ?? []
          : [];
  const counts = data?.summary.counts ?? [];
  const max = Math.max(1, ...counts);

  function answerLabel(value: number | null): string {
    if (value === null || !survey) return "";
    if (survey.kind === "rating") return "★".repeat(value);
    if (survey.kind === "yesno") return value ? "Yes" : "No";
    if (survey.kind === "choice") return main?.options?.[value] ?? `Option ${value + 1}`;
    return "";
  }

  function exportCsv() {
    if (!data) return;
    const quote = (v: string) => `"${v.replace(/"/g, '""')}"`;
    const rows = [
      ["When", "School", "Name", "Email", "Language", "Answer", "Comment", "App version"],
      ...data.answers.map((a) => [a.createdAt, a.schoolCode, a.userName, a.userEmail, a.language, answerLabel(a.value), a.comment, a.appVersion]),
    ];
    const blob = new Blob([rows.map((r) => r.map((v) => quote(String(v ?? ""))).join(",")).join("\n")], { type: "text/csv" });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(blob);
    link.download = `feedback-${id}-round-${data.round}.csv`;
    link.click();
    URL.revokeObjectURL(link.href);
  }

  return (
    <Panel
      title={main?.title ? `Results · ${main.title}` : "Results"}
      description={survey ? `${KINDS[survey.kind].label}. Updates every 15 seconds while open.` : undefined}
      actions={
        <>
          {data && data.rounds.length > 1 ? (
            <Select value={String(data.round)} onChange={(event) => setRound(Number(event.target.value))} className="!min-h-[34px] w-[130px] text-[13px]">
              {data.rounds.map((r) => (
                <option key={r} value={r}>
                  Round {r}
                  {r === survey?.round ? " (now)" : ""}
                </option>
              ))}
            </Select>
          ) : null}
          <Button className="!min-h-[34px] text-[13px]" disabled={!data?.answers.length} onClick={exportCsv}>
            Export CSV
          </Button>
          <Button tone="quiet" className="!min-h-[34px] text-[13px]" onClick={onClose}>
            Close
          </Button>
        </>
      }
    >
      {error ? <Notice tone="error">{error}</Notice> : null}
      {!data ? (
        <p className="text-[13px] text-ink-soft">Loading…</p>
      ) : (
        <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)]">
          <div className="space-y-4">
            <div className="flex items-end gap-6">
              <div>
                <p className="text-[30px] font-bold leading-none text-ink">{data.summary.total}</p>
                <p className="mt-1 text-[12px] text-ink-faint">answer{data.summary.total === 1 ? "" : "s"} in round {data.round}</p>
              </div>
              {survey?.kind === "rating" && data.summary.average != null ? (
                <div>
                  <p className="text-[30px] font-bold leading-none text-ink">
                    {data.summary.average.toFixed(1)}
                    <span className="text-[18px] text-[#F9A825]"> ★</span>
                  </p>
                  <p className="mt-1 text-[12px] text-ink-faint">average</p>
                </div>
              ) : null}
            </div>
            {labels.length ? (
              <ul className="space-y-2">
                {labels.map((label, i) => (
                  <li key={i} className="text-[13px]">
                    <div className="mb-1 flex justify-between gap-3">
                      <span className="truncate text-ink">{label}</span>
                      <span className="shrink-0 text-ink-soft">
                        {counts[i] ?? 0}
                        {data.summary.total ? ` · ${Math.round(((counts[i] ?? 0) / data.summary.total) * 100)}%` : ""}
                      </span>
                    </div>
                    <div className="h-2 overflow-hidden rounded-full bg-surface-alt">
                      <div className="h-full rounded-full bg-brand" style={{ width: `${((counts[i] ?? 0) / max) * 100}%` }} />
                    </div>
                  </li>
                ))}
              </ul>
            ) : null}
          </div>
          <div>
            {data.answers.length === 0 ? (
              <Empty>No answers yet in this round.</Empty>
            ) : (
              <ul className="max-h-[480px] space-y-2 overflow-y-auto pr-1">
                {data.answers.map((a) => (
                  <li key={a.id} className="rounded-[10px] bg-surface-alt/50 px-3 py-2 ring-1 ring-line">
                    <div className="flex flex-wrap items-baseline justify-between gap-2 text-[12px] text-ink-faint">
                      <span>
                        <strong className="text-[13px] text-ink">{a.userName || a.userEmail || "Someone"}</strong>
                        {a.schoolCode ? ` · ${a.schoolCode}` : ""}
                        {a.language ? ` · ${a.language}` : ""}
                      </span>
                      <span>{when(a.createdAt)}</span>
                    </div>
                    {answerLabel(a.value) ? <p className="mt-0.5 text-[13px] font-medium text-ink">{answerLabel(a.value)}</p> : null}
                    {a.comment ? (
                      <p className="mt-0.5 whitespace-pre-wrap text-[13px] text-ink-soft" dir="auto">
                        {a.comment}
                      </p>
                    ) : null}
                  </li>
                ))}
              </ul>
            )}
          </div>
        </div>
      )}
    </Panel>
  );
}
