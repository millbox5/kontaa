"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Building2,
  Check,
  ChevronRight,
  Copy,
  Ellipsis,
  Maximize2,
  MessageSquareHeart,
  MonitorSmartphone,
  MousePointerClick,
  UserRound,
  X,
  type LucideIcon,
} from "lucide-react";

import { Pill } from "@/components/ui";
import type { OfficeComputer, OfficePerson } from "@/lib/office";
import { formatMoment } from "@/lib/records";

const PIXEL = 3;

const HEADS = [
  [
    "................",
    ".....hhhhhh.....",
    "....hhhhhhhh....",
    "....hhhhhhhh....",
    "....hssssssh....",
    "....hsessesh....",
    "....hssssssh....",
    "....hssmmssh....",
    ".....ssssss.....",
  ],
  [
    "................",
    ".....hhhhhh.....",
    "....hhhhhhhh....",
    "....hhhhhhhh....",
    "....hssssssh....",
    "....hsessesh....",
    "....hssssssh....",
    "....hssmmssh....",
    "....hssssssh....",
  ],
  [
    "................",
    ".....hhhhhh.....",
    "....hhhhhhhh....",
    "....hhhhhhhh....",
    "....hssssssh....",
    "....hsessesh....",
    "....hssssssh....",
    "....hssmmssh....",
    ".....hhhhhh.....",
  ],
  [
    "................",
    "....hhhhhhhh....",
    "...hhhhhhhhhh...",
    "...hhhhhhhhhh...",
    "...hhsssssshh...",
    "...hhsesseshh...",
    "...hhsssssshh...",
    "....hssmmssh....",
    ".....ssssss.....",
  ],
];

const TORSO = [
  "....bbbbbbbb....",
  "...bbbbbbbbbb...",
  "..sbbbbbbbbbbs..",
  "..sbbbbbbbbbbs..",
  "...bbbbbbbbbb...",
];

const SPRITES = HEADS.map((head) => [...head, ...TORSO]);
const WRAP_STYLE = 2;

const HAIR = ["#2c2622", "#46342a", "#7a4a2a", "#a96a34", "#1f1f22", "#5b3b2e", "#d1a05c"];
const WRAP = ["#0e7490", "#b45309", "#9d174d", "#4338ca", "#15803d", "#a16207", "#7e22ce", "#be123c"];
const SHIRT = ["#0e38cd", "#2f6fed", "#7c4dff", "#0f9d78", "#e07a1f", "#c2417a", "#475569", "#0b7285"];
const SKIN = ["#f6cfae", "#e8b088", "#cf8d5e", "#9a6238", "#7a4a2a", "#ffd9bd"];
const EYE = "#2a2d35";
const MOUTH = "#a25f52";

type Target = { person?: OfficePerson; computer?: OfficeComputer };

function hash(value: string): number {
  let h = 2166136261;
  for (let i = 0; i < value.length; i += 1) {
    h ^= value.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

function personLook(id: string) {
  const style = hash(`${id}:style`) % SPRITES.length;
  return {
    style,
    colors: {
      h:
        style === WRAP_STYLE
          ? WRAP[hash(`${id}:wrap`) % WRAP.length]
          : HAIR[hash(`${id}:hair`) % HAIR.length],
      s: SKIN[hash(`${id}:skin`) % SKIN.length],
      b: SHIRT[hash(`${id}:shirt`) % SHIRT.length],
      e: EYE,
      m: MOUTH,
    } as Record<string, string | undefined>,
  };
}

function PersonSprite({ id, x, y, away }: { id: string; x: number; y: number; away: boolean }) {
  const { style, colors } = personLook(id);
  return (
    <g transform={`translate(${x} ${y})`} opacity={away ? 0.5 : 1}>
      {SPRITES[style].map((row, rowIndex) =>
        [...row].map((pixel, columnIndex) => {
          const fill = colors[pixel];
          if (!fill) return null;
          return (
            <rect
              key={`${columnIndex}-${rowIndex}`}
              x={columnIndex * PIXEL}
              y={rowIndex * PIXEL}
              width={PIXEL}
              height={PIXEL}
              fill={fill}
            />
          );
        }),
      )}
    </g>
  );
}

function DeskSprite({ id, online, seated }: { id: string; online: boolean; seated: boolean }) {
  const { colors } = personLook(id);
  const skin = colors.s ?? "#e8b088";
  const active = seated && online;
  const screen = online ? "#9bdcff" : "#67717f";
  const glow = online ? "#d9f2ff" : "#8a94a1";

  return (
    <svg viewBox="0 0 160 140" className="office-desk__sprite block w-full" aria-hidden="true">
      <ellipse cx={80} cy={127} rx={62} ry={7} fill="rgba(15, 23, 42, 0.16)" />

      {/* Chair back, peeking around the person. */}
      <rect x={48} y={16} width={64} height={56} rx={8} fill="#3d4450" />
      <rect x={53} y={21} width={54} height={46} rx={6} fill="#4b5462" />
      <rect x={61} y={24} width={38} height={4} rx={2} fill="#596373" />

      {seated ? (
        <g transform="translate(56 24)">
          <g className={active ? "office-typing" : undefined}>
            <PersonSprite id={id} x={0} y={0} away={!online} />
          </g>
        </g>
      ) : null}

      {/* Desk legs and top. */}
      <rect x={22} y={92} width={10} height={31} fill="#b98356" />
      <rect x={22} y={92} width={3} height={31} fill="#a06f45" />
      <rect x={128} y={92} width={10} height={31} fill="#b98356" />
      <rect x={128} y={92} width={3} height={31} fill="#a06f45" />
      <rect x={14} y={64} width={132} height={28} fill="#e8c69a" />
      <rect x={14} y={64} width={132} height={3} fill="#f3d9b6" />
      <rect x={14} y={86} width={132} height={6} fill="#c99a68" />

      {/* Monitor, mug, pens and keyboard. */}
      <rect x={24} y={34} width={38} height={30} rx={2} fill="#272c36" />
      <rect x={27} y={37} width={32} height={23} fill={screen} />
      <rect x={30} y={41} width={16} height={2} fill={glow} opacity={online ? 1 : 0.5} />
      <rect x={30} y={46} width={22} height={2} fill={glow} opacity={online ? 0.72 : 0.35} />
      <rect x={30} y={51} width={12} height={2} fill={glow} opacity={online ? 0.6 : 0.3} />
      <rect x={52} y={53} width={4} height={4} rx={1} fill={online ? "#7ee787" : "#4b5563"} />
      {active ? <rect className="office-screen-caret" x={55} y={41} width={2} height={3} fill="#ffffff" /> : null}
      <rect x={40} y={64} width={6} height={5} fill="#3a404c" />
      <rect x={32} y={69} width={22} height={3} rx={1} fill="#3a404c" />

      <rect x={68} y={67} width={7} height={9} rx={1} fill="#d7b488" />
      <rect x={69.5} y={62} width={1.5} height={6} fill="#f5b041" />
      <rect x={72} y={61} width={1.5} height={7} fill="#8b7cf6" />

      <rect x={76} y={72} width={30} height={8} rx={1.5} fill="#dbe2ea" />
      <rect x={78} y={73} width={26} height={1.5} fill="#aab4c2" />
      <rect x={78} y={76} width={26} height={1.5} fill="#aab4c2" />

      <rect x={109} y={78} width={5} height={7} rx={2} fill="#e2e8f0" />
      {active ? (
        <>
          <circle className="office-click-ring" cx={111.5} cy={81} r={3.5} fill="none" stroke="#0e38cd" strokeWidth={1} />
          <rect className="office-hand office-hand--left" x={82} y={70} width={4} height={5} rx={1.5} fill={skin} />
          <rect className="office-hand office-hand--right" x={97} y={70} width={4} height={5} rx={1.5} fill={skin} />
        </>
      ) : null}

      <rect x={116} y={68} width={9} height={10} rx={1.5} fill="#f8fafc" />
      <rect x={118} y={70} width={5} height={2} fill="#0e38cd" />
      <path d="M125 70h2.5a2.5 2.5 0 0 1 0 5H125" fill="none" stroke="#f8fafc" strokeWidth={1.5} />
    </svg>
  );
}

function deskDetails(person: OfficePerson | undefined, computer: OfficeComputer | undefined): string {
  const computers = person?.computers ?? (computer ? [computer] : []);
  return [
    person?.email,
    person?.role,
    person ? `Account ${person.accountStatus}` : "No user linked",
    ...computers.map((item) => {
      const seen = item.lastSeenAt ? formatMoment(item.lastSeenAt) : "not seen";
      const version = item.appVersion ? ` · v${item.appVersion}` : "";
      return `${item.label} · ${item.online ? "online" : "away"} · ${seen}${version}`;
    }),
  ]
    .filter(Boolean)
    .join("\n");
}

function Desk({
  person,
  computer,
  onOpen,
  onAsk,
}: {
  person?: OfficePerson;
  computer?: OfficeComputer;
  onOpen: () => void;
  onAsk: () => void;
}) {
  const clickTimer = useRef<number | null>(null);

  useEffect(
    () => () => {
      if (clickTimer.current !== null) window.clearTimeout(clickTimer.current);
    },
    [],
  );

  const online = person ? person.online : Boolean(computer?.online);
  const seated = Boolean(person);
  const id = person?.id ?? computer?.id ?? "open-desk";
  const name = person?.name ?? computer?.label ?? "Open desk";
  const paused = person ? !person.enabled : false;

  const status = paused ? "Paused" : online ? "Online" : "Away";
  const primary = person?.computers[0];
  const extra = person && person.computers.length > 1 ? ` +${person.computers.length - 1}` : "";
  const detail = person
    ? primary
      ? `${primary.label}${extra}`
      : "No computer yet"
    : "No user linked";

  const dot = paused ? "bg-warning" : online ? "bg-success" : "bg-ink-faint/50";

  function handleClick() {
    if (clickTimer.current !== null) return;
    clickTimer.current = window.setTimeout(() => {
      clickTimer.current = null;
      onOpen();
    }, 220);
  }

  function handleDoubleClick() {
    if (clickTimer.current !== null) {
      window.clearTimeout(clickTimer.current);
      clickTimer.current = null;
    }
    onAsk();
  }

  return (
    <li className="flex w-full flex-col items-center">
      <button
        type="button"
        onClick={handleClick}
        onDoubleClick={handleDoubleClick}
        onKeyDown={(event) => {
          if (event.key === "Enter" || event.key === " ") {
            event.preventDefault();
            onOpen();
          }
        }}
        aria-label={`${name}. ${status}. ${detail}. Open actions${person ? "; double-click to ask feedback" : ""}.`}
        title={person ? `${name} — click for actions, double-click to ask feedback` : `${name} — click for actions`}
        className="office-desk group relative flex w-full cursor-pointer flex-col items-center rounded-[12px] text-left outline-none focus-visible:ring-2 focus-visible:ring-primary/60"
      >
        <DeskSprite id={id} online={online} seated={seated} />
        <span
          className="office-desk__tag mt-0.5 block w-full rounded-[9px] bg-surface/90 px-2.5 py-1.5 shadow-sm ring-1 ring-card-bd backdrop-blur"
          title={deskDetails(person, computer)}
        >
          <span className="flex items-center gap-1.5">
            <span
              className={`size-1.5 shrink-0 rounded-full ${dot} ${online && !paused ? "office-live-dot" : ""}`}
              aria-hidden
            />
            <span className="min-w-0 flex-1 truncate text-[11.5px] font-semibold text-ink">{name}</span>
          </span>
          <span className="mt-0.5 block truncate text-[10px] text-ink-faint">
            {status} · {detail}
          </span>
        </span>
        <span
          className="pointer-events-none absolute right-0 top-0 grid size-5 place-items-center rounded-full bg-surface/90 text-ink-soft opacity-0 ring-1 ring-card-bd transition-opacity group-hover:opacity-100 group-focus-visible:opacity-100"
          aria-hidden
        >
          <Ellipsis size={12} />
        </span>
      </button>
    </li>
  );
}

function WallDecor() {
  return (
    <div className="office-room__wall" aria-hidden="true">
      <div className="office-whiteboard">
        <span style={{ height: "42%", background: "#7ccf6a" }} />
        <span style={{ height: "68%", background: "#f5b041" }} />
        <span style={{ height: "52%", background: "#9b8cff" }} />
        <span style={{ height: "82%", background: "#5aa9e6" }} />
      </div>
      <div className="office-clock" />
      <div className="office-posters">
        <span />
        <span />
      </div>
      <div className="office-door" />
      <svg className="office-extinguisher" viewBox="0 0 20 38">
        <rect x={5} y={10} width={10} height={22} rx={2} fill="#d64545" />
        <rect x={5} y={10} width={10} height={3} fill="#b23a3a" />
        <rect x={7} y={4} width={6} height={7} rx={1} fill="#3f4754" />
        <rect x={9} y={1} width={2} height={4} fill="#3f4754" />
        <path d="M15 11h3v9" fill="none" stroke="#3f4754" strokeWidth={2} />
        <rect x={3} y={32} width={14} height={3} rx={1} fill="#b23a3a" />
        <rect x={8} y={16} width={4} height={6} rx={1} fill="#f8fafc" opacity={0.8} />
      </svg>
    </div>
  );
}

function OfficeRoom({
  people,
  unassigned,
  fullscreen = false,
  onOpen,
  onAsk,
}: {
  people: OfficePerson[];
  unassigned: OfficeComputer[];
  fullscreen?: boolean;
  onOpen: (target: Target) => void;
  onAsk: (person: OfficePerson) => void;
}) {
  return (
    <div className={`office-room${fullscreen ? " office-room--full" : ""}`}>
      <WallDecor />
      <div className="office-room__floor">
        <ul className="office-room__desks">
          {people.map((person) => (
            <Desk
              key={person.id}
              person={person}
              onOpen={() => onOpen({ person })}
              onAsk={() => onAsk(person)}
            />
          ))}
          {unassigned.map((computer) => (
            <Desk
              key={computer.id}
              computer={computer}
              onOpen={() => onOpen({ computer })}
              onAsk={() => onOpen({ computer })}
            />
          ))}
        </ul>
      </div>
    </div>
  );
}

function SceneLegend({
  people,
  unassigned,
  onFullscreen,
}: {
  people: OfficePerson[];
  unassigned: OfficeComputer[];
  onFullscreen?: () => void;
}) {
  const paused = people.filter((person) => !person.enabled).length;
  const open = unassigned.length;

  return (
    <div className="mb-2.5 flex flex-wrap items-center gap-x-4 gap-y-1.5 text-[11px] text-ink-soft">
      <span className="inline-flex items-center gap-1.5">
        <span className="size-2 rounded-full bg-success" /> Online
      </span>
      <span className="inline-flex items-center gap-1.5">
        <span className="size-2 rounded-full bg-ink-faint/40" /> Away
      </span>
      {paused ? (
        <span className="inline-flex items-center gap-1.5">
          <span className="size-2 rounded-full bg-warning" /> Account paused
        </span>
      ) : null}
      <span className="hidden items-center gap-1 text-ink-faint lg:inline-flex">
        <MousePointerClick size={11} /> Click a desk for actions · double-click to ask feedback
      </span>
      <span className="ml-auto flex items-center gap-2.5">
        <span>
          {people.length} seated · {open} open {open === 1 ? "desk" : "desks"}
        </span>
        {onFullscreen ? (
          <button
            type="button"
            onClick={onFullscreen}
            className="inline-flex cursor-pointer items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-medium text-ink-soft ring-1 ring-line transition-colors hover:bg-surface-alt hover:text-ink"
          >
            <Maximize2 size={12} /> Full screen
          </button>
        ) : null}
      </span>
    </div>
  );
}

function ActionLink({
  href,
  icon: Icon,
  label,
  onNavigate,
}: {
  href: string;
  icon: LucideIcon;
  label: string;
  onNavigate: () => void;
}) {
  return (
    <Link
      href={href}
      onClick={onNavigate}
      className="inline-flex items-center gap-2 rounded-[10px] bg-surface-alt px-3 py-2.5 text-[12.5px] font-medium text-ink ring-1 ring-line transition-colors hover:bg-surface-raised"
    >
      <Icon size={14} className="shrink-0 text-ink-soft" />
      <span className="truncate">{label}</span>
    </Link>
  );
}

function ActionButton({
  icon: Icon,
  label,
  onClick,
}: {
  icon: LucideIcon;
  label: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="inline-flex cursor-pointer items-center gap-2 rounded-[10px] bg-surface-alt px-3 py-2.5 text-left text-[12.5px] font-medium text-ink ring-1 ring-line transition-colors hover:bg-surface-raised"
    >
      <Icon size={14} className="shrink-0 text-ink-soft" />
      <span className="truncate">{label}</span>
    </button>
  );
}

function PersonDialog({
  target,
  schoolCode,
  schoolName,
  copied,
  onCopy,
  onClose,
  onFullscreen,
}: {
  target: Target;
  schoolCode: string;
  schoolName: string;
  copied: string;
  onCopy: (value: string, key: string) => void;
  onClose: () => void;
  onFullscreen: () => void;
}) {
  const person = target.person;
  const computer = target.computer;
  const name = person?.name ?? computer?.label ?? "Open desk";
  const online = person ? person.online : Boolean(computer?.online);
  const paused = person ? !person.enabled : false;
  const computers = person?.computers ?? (computer ? [computer] : []);
  const emailKey = "email";

  const feedbackHref =
    person && schoolCode
      ? `/feedback?school=${encodeURIComponent(schoolCode)}&person=${encodeURIComponent(person.id)}`
      : "";
  const accountHref = person
    ? `/accounts?${schoolCode ? `school=${encodeURIComponent(schoolCode)}&` : ""}q=${encodeURIComponent(
        person.email || person.name,
      )}`
    : "";
  const schoolHref = schoolCode
    ? `/accounts?school=${encodeURIComponent(schoolCode)}`
    : "/accounts";

  return (
    <div className="fixed inset-0 z-[80] flex items-end justify-center p-3 sm:items-center sm:p-6">
      <button
        type="button"
        aria-label="Close actions"
        onClick={onClose}
        className="absolute inset-0 cursor-default bg-black/60 backdrop-blur-sm"
      />
      <div
        role="dialog"
        aria-modal="true"
        aria-label={`${name} actions`}
        className="relative flex max-h-[calc(100dvh-1.5rem)] w-full max-w-[440px] flex-col overflow-hidden rounded-[18px] bg-surface shadow-pop ring-1 ring-card-bd"
      >
        <div className="flex items-start gap-3 border-b border-divider bg-surface-alt/50 p-4 sm:p-5">
          <div className="grid size-12 shrink-0 place-items-center overflow-hidden rounded-[12px] bg-[#f3c9a1] ring-1 ring-black/5">
            {person ? (
              <svg viewBox="0 0 48 42" className="h-10 w-10" aria-hidden="true">
                <PersonSprite id={person.id} x={0} y={0} away={!person.online} />
              </svg>
            ) : (
              <MonitorSmartphone size={20} className="text-[#8a5a3a]" />
            )}
          </div>
          <div className="min-w-0 flex-1">
            <h3 className="truncate text-[16px] font-bold text-ink">{name}</h3>
            <p className="truncate text-[12px] text-ink-soft">
              {person
                ? [person.email, person.role].filter(Boolean).join(" · ") || "Kontaa user"
                : "Computer · no user linked"}
            </p>
            <div className="mt-2 flex flex-wrap gap-1.5">
              <Pill tone={paused ? "pending" : online ? "active" : "neutral"}>
                {paused ? "paused" : online ? "online" : "away"}
              </Pill>
              {person ? (
                <Pill tone={person.enabled ? "active" : "revoked"}>{person.accountStatus}</Pill>
              ) : null}
              {schoolName ? (
                <span className="inline-flex max-w-[180px] items-center truncate rounded-full bg-surface-alt px-2.5 py-0.5 text-[11px] text-ink-soft ring-1 ring-line">
                  {schoolName}
                </span>
              ) : null}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close actions"
            className="grid size-8 shrink-0 cursor-pointer place-items-center rounded-[9px] text-ink-soft ring-1 ring-line hover:bg-surface-alt hover:text-ink"
          >
            <X size={15} />
          </button>
        </div>

        <div className="min-h-0 flex-1 overflow-y-auto p-4 sm:p-5">
          <div className="space-y-1.5">
            {computers.length ? (
              computers.map((item) => (
                <div
                  key={item.id}
                  className="flex items-center gap-2.5 rounded-[10px] bg-surface-alt px-3 py-2 ring-1 ring-line/60"
                >
                  <span
                    className={`size-2 shrink-0 rounded-full ${item.online ? "bg-success" : "bg-ink-faint/40"}`}
                    aria-hidden
                  />
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[12.5px] font-medium text-ink">{item.label}</span>
                    <span className="block truncate text-[10.5px] text-ink-faint">
                      {item.online ? "Online" : "Away"}
                      {item.appVersion ? ` · v${item.appVersion}` : ""}
                      {item.lastSeenAt ? ` · ${formatMoment(item.lastSeenAt)}` : " · not seen"}
                    </span>
                  </span>
                  {item.installId ? (
                    <button
                      type="button"
                      onClick={() => onCopy(item.installId, `install:${item.id}`)}
                      title="Copy install ID"
                      aria-label={`Copy install ID for ${item.label}`}
                      className="grid size-7 shrink-0 cursor-pointer place-items-center rounded-[8px] text-ink-faint ring-1 ring-line hover:bg-surface-raised hover:text-ink"
                    >
                      {copied === `install:${item.id}` ? <Check size={13} /> : <Copy size={13} />}
                    </button>
                  ) : null}
                </div>
              ))
            ) : (
              <p className="rounded-[10px] bg-surface-alt px-3 py-2.5 text-[12px] text-ink-faint">
                No computer connected yet.
              </p>
            )}
          </div>

          <div className="mt-4 space-y-2">
            {person && feedbackHref ? (
              <Link
                href={feedbackHref}
                onClick={onClose}
                className="flex items-center gap-2.5 rounded-[11px] bg-brand px-3.5 py-2.5 text-white transition-colors hover:bg-brand-hover"
              >
                <MessageSquareHeart size={16} className="shrink-0" />
                <span className="min-w-0 flex-1">
                  <span className="block text-[13px] font-semibold">Ask for feedback</span>
                  <span className="block text-[10.5px] text-white/70">
                    Private popup · double-click shortcut
                  </span>
                </span>
                <ChevronRight size={14} className="shrink-0 opacity-70" />
              </Link>
            ) : null}
            <div className="grid gap-2 sm:grid-cols-2">
              {person ? (
                <ActionLink
                  href={accountHref}
                  icon={UserRound}
                  label="View account"
                  onNavigate={onClose}
                />
              ) : null}
              <ActionLink
                href={schoolHref}
                icon={Building2}
                label={schoolCode ? "Open school" : "Open accounts"}
                onNavigate={onClose}
              />
              {person?.email ? (
                <ActionButton
                  icon={copied === emailKey ? Check : Copy}
                  label={copied === emailKey ? "Email copied" : "Copy email"}
                  onClick={() => onCopy(person.email, emailKey)}
                />
              ) : null}
              <ActionButton icon={Maximize2} label="Full-screen office" onClick={onFullscreen} />
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}

function FullscreenOffice({
  people,
  unassigned,
  schoolName,
  onClose,
  onOpen,
  onAsk,
}: {
  people: OfficePerson[];
  unassigned: OfficeComputer[];
  schoolName: string;
  onClose: () => void;
  onOpen: (target: Target) => void;
  onAsk: (person: OfficePerson) => void;
}) {
  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-label={`Full-screen office for ${schoolName}`}
      className="fixed inset-0 z-[70] flex flex-col bg-black/75 p-2 backdrop-blur-sm sm:p-5"
    >
      <div className="mx-auto flex min-h-0 w-full max-w-[1500px] flex-1 flex-col overflow-hidden rounded-[20px] bg-canvas ring-1 ring-white/10">
        <header className="flex items-center gap-3 border-b border-line px-4 py-3 sm:px-6">
          <div className="min-w-0">
            <p className="text-[10.5px] font-medium uppercase tracking-[0.14em] text-primary">
              Virtual office
            </p>
            <h2 className="truncate text-[15px] font-bold text-ink sm:text-[17px]">{schoolName}</h2>
          </div>
          <span className="ml-auto hidden text-[12px] text-ink-soft md:inline">
            {people.length} seated · {unassigned.length} open{" "}
            {unassigned.length === 1 ? "desk" : "desks"}
          </span>
          <span className="hidden text-[11px] text-ink-faint lg:inline">
            Click a desk for actions · double-click to ask feedback
          </span>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close full-screen office"
            className="grid size-9 shrink-0 cursor-pointer place-items-center rounded-[10px] text-ink-soft ring-1 ring-line hover:bg-surface-alt hover:text-ink"
          >
            <X size={16} />
          </button>
        </header>
        <div className="min-h-0 flex-1 overflow-auto p-3 sm:p-6">
          <OfficeRoom
            people={people}
            unassigned={unassigned}
            fullscreen
            onOpen={onOpen}
            onAsk={onAsk}
          />
        </div>
      </div>
    </div>
  );
}

export function OfficeScene({
  people,
  unassigned = [],
  schoolCode = "",
  schoolName = "Virtual office",
}: {
  people: OfficePerson[];
  unassigned?: OfficeComputer[];
  schoolCode?: string;
  schoolName?: string;
}) {
  const router = useRouter();
  const [selected, setSelected] = useState<Target | null>(null);
  const [fullscreen, setFullscreen] = useState(false);
  const [copied, setCopied] = useState("");

  useEffect(() => {
    if (!selected && !fullscreen) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (selected) setSelected(null);
      else setFullscreen(false);
    };
    window.addEventListener("keydown", onKey);
    const previous = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      window.removeEventListener("keydown", onKey);
      document.body.style.overflow = previous;
    };
  }, [selected, fullscreen]);

  async function copy(value: string, key: string) {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(key);
      window.setTimeout(() => setCopied(""), 1600);
    } catch {
      // Clipboard access can be blocked; the action is a no-op in that case.
    }
  }

  function askFeedback(person: OfficePerson) {
    if (!schoolCode) return;
    setSelected(null);
    router.push(
      `/feedback?school=${encodeURIComponent(schoolCode)}&person=${encodeURIComponent(person.id)}`,
    );
  }

  function openFullscreen() {
    setSelected(null);
    setFullscreen(true);
  }

  return (
    <div>
      <SceneLegend people={people} unassigned={unassigned} onFullscreen={openFullscreen} />
      <OfficeRoom
        people={people}
        unassigned={unassigned}
        onOpen={setSelected}
        onAsk={askFeedback}
      />
      {selected
        ? createPortal(
            <PersonDialog
              target={selected}
              schoolCode={schoolCode}
              schoolName={schoolName}
              copied={copied}
              onCopy={copy}
              onClose={() => setSelected(null)}
              onFullscreen={openFullscreen}
            />,
            document.body,
          )
        : null}
      {fullscreen
        ? createPortal(
            <FullscreenOffice
              people={people}
              unassigned={unassigned}
              schoolName={schoolName}
              onClose={() => setFullscreen(false)}
              onOpen={setSelected}
              onAsk={askFeedback}
            />,
            document.body,
          )
        : null}
    </div>
  );
}
