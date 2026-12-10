import type { OfficeComputer, OfficePerson } from "@/lib/office";
import { formatMoment } from "@/lib/records";

const PIXEL = 3;

/**
 * A seated colleague, 16 x 14 pixels. Only the bust shows above the desk; the
 * desk top paints over the bottom rows so the sprite reads as sitting behind it.
 */
const BODY = [
  "................",
  ".....hhhhhh.....",
  "....hhhhhhhh....",
  "....hhhhhhhh....",
  "....hssssssh....",
  "....hsessesh....",
  "....hssssssh....",
  "....hssmmssh....",
  ".....ssssss.....",
  "....bbbbbbbb....",
  "...bbbbbbbbbb...",
  "..sbbbbbbbbbbs..",
  "..sbbbbbbbbbbs..",
  "...bbbbbbbbbb...",
];

const HAIR = ["#2c2622", "#46342a", "#7a4a2a", "#a96a34", "#1f1f22", "#5b3b2e", "#d1a05c"];
const SHIRT = ["#0e38cd", "#2f6fed", "#7c4dff", "#0f9d78", "#e07a1f", "#c2417a", "#475569", "#0b7285"];
const SKIN = ["#f6cfae", "#e8b088", "#cf8d5e", "#9a6238", "#7a4a2a", "#ffd9bd"];
const EYE = "#2a2d35";
const MOUTH = "#a25f52";

function hash(value: string): number {
  let h = 2166136261;
  for (let i = 0; i < value.length; i += 1) {
    h ^= value.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

function PersonSprite({ id, x, y, away }: { id: string; x: number; y: number; away: boolean }) {
  const colors: Record<string, string | undefined> = {
    h: HAIR[hash(`${id}:hair`) % HAIR.length],
    s: SKIN[hash(`${id}:skin`) % SKIN.length],
    b: SHIRT[hash(`${id}:shirt`) % SHIRT.length],
    e: EYE,
    m: MOUTH,
  };

  return (
    <g transform={`translate(${x} ${y})`} opacity={away ? 0.5 : 1}>
      {BODY.map((row, rowIndex) =>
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
  const screen = online ? "#9bdcff" : "#67717f";
  const glow = online ? "#d9f2ff" : "#8a94a1";

  return (
    <svg viewBox="0 0 160 140" className="block w-full" aria-hidden="true">
      <ellipse cx={80} cy={127} rx={62} ry={7} fill="rgba(15, 23, 42, 0.16)" />

      {/* Chair back, peeking around the person. */}
      <rect x={48} y={16} width={64} height={56} rx={8} fill="#3d4450" />
      <rect x={53} y={21} width={54} height={46} rx={6} fill="#4b5462" />
      <rect x={61} y={24} width={38} height={4} rx={2} fill="#596373" />

      {seated ? <PersonSprite id={id} x={56} y={24} away={!online} /> : null}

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
      <rect x={40} y={64} width={6} height={5} fill="#3a404c" />
      <rect x={32} y={69} width={22} height={3} rx={1} fill="#3a404c" />

      <rect x={68} y={67} width={7} height={9} rx={1} fill="#d7b488" />
      <rect x={69.5} y={62} width={1.5} height={6} fill="#f5b041" />
      <rect x={72} y={61} width={1.5} height={7} fill="#8b7cf6" />

      <rect x={76} y={72} width={30} height={8} rx={1.5} fill="#dbe2ea" />
      <rect x={78} y={73} width={26} height={1.5} fill="#aab4c2" />
      <rect x={78} y={76} width={26} height={1.5} fill="#aab4c2" />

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

function Desk({ person, computer }: { person?: OfficePerson; computer?: OfficeComputer }) {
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

  return (
    <li className="flex w-full max-w-[176px] flex-col items-center">
      <DeskSprite id={id} online={online} seated={seated} />
      <div
        className="mt-0.5 w-full rounded-[9px] bg-surface/90 px-2.5 py-1.5 shadow-sm ring-1 ring-card-bd backdrop-blur"
        title={deskDetails(person, computer)}
      >
        <div className="flex items-center gap-1.5">
          <span className={`size-1.5 shrink-0 rounded-full ${dot}`} />
          <p className="min-w-0 flex-1 truncate text-[11.5px] font-semibold text-ink">{name}</p>
        </div>
        <p className="mt-0.5 truncate text-[10px] text-ink-faint">
          {status} · {detail}
        </p>
      </div>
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

export function OfficeScene({
  people,
  unassigned = [],
}: {
  people: OfficePerson[];
  unassigned?: OfficeComputer[];
}) {
  const paused = people.filter((person) => !person.enabled).length;
  const open = unassigned.length;

  return (
    <div>
      <div className="mb-2.5 flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] text-ink-soft">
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
        <span className="ml-auto">
          {people.length} seated · {open} open {open === 1 ? "desk" : "desks"}
        </span>
      </div>

      <div className="office-room">
        <WallDecor />
        <div className="office-room__floor">
          <ul className="office-room__desks">
            {people.map((person) => (
              <Desk key={person.id} person={person} />
            ))}
            {unassigned.map((computer) => (
              <Desk key={computer.id} computer={computer} />
            ))}
          </ul>
        </div>
      </div>
    </div>
  );
}
