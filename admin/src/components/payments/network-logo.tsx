/**
 * The mobile money network behind a Rwandan phone number.
 *
 * Numbers are stored in international form (25078…), so the operator is the
 * first two digits after the country code: 78/79 is MTN, 72/73 is Airtel.
 * These marks are drawn inline, like the panel's icons, so a payment row never
 * waits on an external image.
 */

export type MobileNetwork = "mtn" | "airtel" | "unknown";

const LABELS: Record<MobileNetwork, string> = {
  mtn: "MTN MoMo",
  airtel: "Airtel Money",
  unknown: "Mobile money",
};

export function networkOf(phone: string): MobileNetwork {
  const digits = (phone || "").replace(/\D/g, "");
  const local = digits.startsWith("250")
    ? digits.slice(3)
    : digits.replace(/^0+/, "");
  if (/^7[89]/.test(local)) return "mtn";
  if (/^7[23]/.test(local)) return "airtel";
  return "unknown";
}

export function networkLabel(phone: string): string {
  return LABELS[networkOf(phone)];
}

/** A small branded tile for the network that will charge the school. */
export function NetworkLogo({
  phone,
  size = 28,
  showName = false,
}: {
  phone: string;
  size?: number;
  showName?: boolean;
}) {
  const network = networkOf(phone);
  const label = LABELS[network];
  return (
    <span className="inline-flex items-center gap-2" title={label}>
      <span
        aria-label={label}
        className="grid shrink-0 place-items-center overflow-hidden rounded-[7px] ring-1 ring-black/10 dark:ring-white/10"
        style={{ width: size, height: size }}
      >
        {network === "mtn" ? (
          <MtnMark size={size} />
        ) : network === "airtel" ? (
          <AirtelMark size={size} />
        ) : (
          <svg width={size} height={size} viewBox="0 0 40 40" aria-hidden>
            <rect width="40" height="40" fill="currentColor" opacity="0.12" />
            <g
              fill="none"
              stroke="currentColor"
              strokeWidth="2.4"
              strokeLinecap="round"
              className="text-ink-faint"
            >
              <rect x="12" y="8" width="16" height="24" rx="3" />
              <path d="M17 28h6" />
            </g>
          </svg>
        )}
      </span>
      {showName ? (
        <span className="text-[12.5px] text-ink-soft">{label}</span>
      ) : null}
    </span>
  );
}

function MtnMark({ size }: { size: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 40 40" aria-hidden>
      <rect width="40" height="40" fill="#ffcc00" />
      <text
        x="20"
        y="25"
        textAnchor="middle"
        fontFamily="Arial, Helvetica, sans-serif"
        fontSize="12"
        fontWeight="800"
        fontStyle="italic"
        letterSpacing="0.4"
        fill="#111111"
      >
        MTN
      </text>
    </svg>
  );
}

function AirtelMark({ size }: { size: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 40 40" aria-hidden>
      <rect width="40" height="40" fill="#e31313" />
      <text
        x="20"
        y="24"
        textAnchor="middle"
        fontFamily="Arial, Helvetica, sans-serif"
        fontSize="10.5"
        fontWeight="700"
        fill="#ffffff"
      >
        airtel
      </text>
      <path
        d="M10 29c6 3.4 14 3.4 20 0"
        fill="none"
        stroke="#ffffff"
        strokeWidth="1.6"
        strokeLinecap="round"
      />
    </svg>
  );
}
