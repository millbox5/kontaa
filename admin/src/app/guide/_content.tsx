"use client";

import { useState } from "react";

const API = "https://api.kontaa.kaascan.com";

const LINUX_SCRIPT = `INFO=$(curl -fsSL "${API}/api/v1/app/update?platform=linux&currentVersion=0.0.0")
URL=$(echo "$INFO" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('downloadUrl',''))")
if [ -z "$URL" ]; then echo "Kontaa is already up to date."; exit 0; fi
curl -fL "${API}$URL" -o /tmp/kontaa-update.tar.gz
mkdir -p ~/kontaa
tar -xzf /tmp/kontaa-update.tar.gz -C ~/kontaa/
chmod +x ~/kontaa/kontaa 2>/dev/null || true
echo "Done. Restart Kontaa."`;

const WIN_SCRIPT = `$r = Invoke-RestMethod "${API}/api/v1/app/update?platform=windows&currentVersion=0.0.0"
if ($r.upToDate) { Write-Host "Kontaa is already up to date."; exit }
$zip = "$env:TEMP\\kontaa-update.zip"
Invoke-WebRequest "${API}$($r.downloadUrl)" -OutFile $zip
$dest = "$env:USERPROFILE\\Kontaa"
Expand-Archive $zip -DestinationPath $dest -Force
Write-Host "Done. Restart Kontaa from $dest"`;

type Platform = "android" | "linux" | "windows";

export function GuideContent() {
  const [tab, setTab] = useState<Platform>("android");
  const [copied, setCopied] = useState(false);

  function copy(text: string) {
    navigator.clipboard.writeText(text).then(() => {
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    });
  }

  return (
    <main style={mainStyle}>
      <div style={{ marginBottom: 40 }}>
        <span style={badgeStyle}>Kontaa</span>
        <h1 style={{ fontSize: 32, fontWeight: 800, margin: "12px 0 8px" }}>
          How to Update Kontaa
        </h1>
        <p style={{ color: "#6b7280", margin: 0 }}>
          Follow the steps for your device. The app also checks for updates
          automatically every time it starts.
        </p>
      </div>

      {/* Platform tabs */}
      <div style={{ display: "flex", gap: 8, marginBottom: 32 }}>
        {(["android", "windows", "linux"] as Platform[]).map((p) => (
          <button
            key={p}
            onClick={() => setTab(p)}
            style={{
              padding: "8px 20px",
              borderRadius: 8,
              border: tab === p ? "none" : "1px solid var(--color-line, #334155)",
              background: tab === p ? "#ea580c" : "var(--color-surface-alt, #1e293b)",
              color: tab === p ? "#fff" : "var(--color-ink-soft, #94a3b8)",
              fontWeight: 600,
              fontSize: 14,
              cursor: "pointer",
              textTransform: "capitalize",
            }}
          >
            {p === "android" ? "Android" : p === "windows" ? "Windows" : "Linux"}
          </button>
        ))}
      </div>

      {/* Android */}
      {tab === "android" && (
        <div>
          <p style={leadStyle}>
            Kontaa on Android updates automatically through the{" "}
            <strong>Google Play Store</strong>. To trigger an update manually:
          </p>
          <Steps
            steps={[
              "Open the Google Play Store app on your Android device.",
              'Tap the profile icon in the top-right corner, then select "Manage apps & device".',
              'Under "Updates available", find Kontaa and tap Update.',
              "Wait for the download to finish, then open Kontaa.",
            ]}
          />
          <Note>
            If you don&apos;t see Kontaa in the update list, your app is
            already on the latest version.
          </Note>
        </div>
      )}

      {/* Windows */}
      {tab === "windows" && (
        <div>
          <p style={leadStyle}>
            Kontaa for Windows updates itself automatically on startup. To
            apply an update manually, open{" "}
            <strong>PowerShell</strong> (press{" "}
            <Kbd>Win + R</Kbd>, type <code style={inlineCode}>powershell</code>
            , press Enter) and run:
          </p>
          <CodeBlock
            code={WIN_SCRIPT}
            lang="powershell"
            onCopy={() => copy(WIN_SCRIPT)}
            copied={copied}
          />
          <Steps
            label="What the script does"
            steps={[
              "Asks the Kontaa update server if a newer version exists.",
              "Downloads the update zip to your Temp folder.",
              `Extracts it to %USERPROFILE%\\Kontaa, replacing old files.`,
              "Tells you to restart — the new version is now in place.",
            ]}
          />
          <Note>
            After the script finishes, close any open Kontaa window and
            reopen it from <code style={inlineCode}>%USERPROFILE%\Kontaa\kontaa.exe</code>.
          </Note>
        </div>
      )}

      {/* Linux */}
      {tab === "linux" && (
        <div>
          <p style={leadStyle}>
            Kontaa for Linux updates itself automatically on startup. To apply
            an update manually, open a <strong>Terminal</strong> and run:
          </p>
          <CodeBlock
            code={LINUX_SCRIPT}
            lang="bash"
            onCopy={() => copy(LINUX_SCRIPT)}
            copied={copied}
          />
          <Steps
            label="What the script does"
            steps={[
              "Calls the Kontaa update server to find the latest version.",
              "Downloads the archive to /tmp if an update is available.",
              "Extracts it to ~/kontaa/, overwriting the old files.",
              "Tells you to restart — the new version is now in place.",
            ]}
          />
          <Note>
            After the script finishes, close any open Kontaa window and
            reopen it with <code style={inlineCode}>~/kontaa/kontaa</code>.
            If you installed Kontaa elsewhere, replace <code style={inlineCode}>~/kontaa/</code> with
            your installation path.
          </Note>
        </div>
      )}

      <footer style={footerStyle}>
        Need help?{" "}
        <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
          support@kontaa.kaascan.com
        </a>
        <span style={{ margin: "0 8px", color: "#d1d5db" }}>·</span>
        <a href="/privacy" style={linkStyle}>
          Privacy Policy
        </a>
      </footer>
    </main>
  );
}

function Steps({
  steps,
  label = "Steps",
}: {
  steps: string[];
  label?: string;
}) {
  return (
    <div style={{ margin: "16px 0 20px" }}>
      <p style={{ fontWeight: 600, fontSize: 14, color: "var(--color-ink, #f1f5f9)", margin: "0 0 10px" }}>
        {label}
      </p>
      <ol style={{ paddingLeft: 20, margin: 0 }}>
        {steps.map((s, i) => (
          <li key={i} style={{ marginBottom: 8, color: "var(--color-ink-soft, #94a3b8)", lineHeight: 1.6 }}>
            {s}
          </li>
        ))}
      </ol>
    </div>
  );
}

function CodeBlock({
  code,
  lang,
  onCopy,
  copied,
}: {
  code: string;
  lang: string;
  onCopy: () => void;
  copied: boolean;
}) {
  return (
    <div
      style={{
        position: "relative",
        background: "#1e1e2e",
        borderRadius: 10,
        margin: "16px 0",
        overflow: "hidden",
      }}
    >
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          padding: "10px 16px 8px",
          borderBottom: "1px solid #313244",
        }}
      >
        <span style={{ fontSize: 12, color: "#6c7086", fontFamily: "monospace" }}>
          {lang}
        </span>
        <button
          onClick={onCopy}
          style={{
            background: copied ? "#22c55e22" : "#313244",
            border: "none",
            borderRadius: 6,
            color: copied ? "#22c55e" : "#cdd6f4",
            fontSize: 12,
            fontWeight: 600,
            padding: "4px 12px",
            cursor: "pointer",
          }}
        >
          {copied ? "Copied!" : "Copy"}
        </button>
      </div>
      <pre
        style={{
          margin: 0,
          padding: "16px",
          overflowX: "auto",
          fontSize: 13,
          lineHeight: 1.65,
          color: "#cdd6f4",
          fontFamily: "'JetBrains Mono', 'Cascadia Code', Consolas, monospace",
          whiteSpace: "pre",
        }}
      >
        {code}
      </pre>
    </div>
  );
}

function Note({ children }: { children: React.ReactNode }) {
  return (
    <div
      style={{
        background: "rgba(234,88,12,0.08)",
        border: "1px solid rgba(234,88,12,0.25)",
        borderRadius: 8,
        padding: "12px 16px",
        fontSize: 14,
        color: "var(--color-ink-soft, #94a3b8)",
        marginTop: 16,
        lineHeight: 1.6,
      }}
    >
      <strong style={{ color: "#ea580c" }}>Note: </strong>
      {children}
    </div>
  );
}

function Kbd({ children }: { children: React.ReactNode }) {
  return (
    <kbd
      style={{
        background: "#f3f4f6",
        border: "1px solid #d1d5db",
        borderRadius: 4,
        padding: "1px 6px",
        fontSize: 13,
        fontFamily: "monospace",
        color: "#111827",
      }}
    >
      {children}
    </kbd>
  );
}

const mainStyle: React.CSSProperties = {
  fontFamily:
    "system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif",
  maxWidth: 760,
  margin: "0 auto",
  padding: "48px 24px 80px",
  color: "var(--color-ink, #f1f5f9)",
  lineHeight: 1.7,
};

const badgeStyle: React.CSSProperties = {
  display: "inline-block",
  background: "#ea580c",
  color: "#fff",
  fontWeight: 700,
  fontSize: 13,
  letterSpacing: "0.08em",
  textTransform: "uppercase",
  padding: "4px 12px",
  borderRadius: 4,
};

const leadStyle: React.CSSProperties = {
  fontSize: 16,
  color: "var(--color-ink-soft, #94a3b8)",
  margin: "0 0 4px",
};

const inlineCode: React.CSSProperties = {
  background: "var(--color-surface-alt, #1e293b)",
  borderRadius: 4,
  padding: "1px 5px",
  fontFamily: "monospace",
  fontSize: 13,
  color: "var(--color-ink, #f1f5f9)",
};

const footerStyle: React.CSSProperties = {
  marginTop: 48,
  paddingTop: 24,
  borderTop: "1px solid var(--color-line, #334155)",
  color: "var(--color-ink-faint, #64748b)",
  fontSize: 13,
};

const linkStyle: React.CSSProperties = {
  color: "#ea580c",
  textDecoration: "none",
};
