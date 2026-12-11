import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Privacy Policy – Kontaa",
  description: "How Kontaa collects, uses, and protects your personal data.",
};

const TEXT   = "#e2e8f0";
const MUTED  = "#94a3b8";
const FAINT  = "#64748b";
const BORDER = "#1e293b";
const BRAND  = "#ea580c";

export default function PrivacyPolicyPage() {
  return (
    <main style={mainStyle}>
      <div style={{ marginBottom: 40 }}>
        <span style={badgeStyle}>Kontaa</span>
        <h1 style={{ fontSize: 32, fontWeight: 800, margin: "12px 0 8px", color: "#fff" }}>
          Privacy Policy
        </h1>
        <p style={{ color: MUTED, fontSize: 14, margin: 0 }}>
          Effective date: 1 June 2025 &nbsp;·&nbsp; Last updated: 11 December 2025
        </p>
      </div>

      <section style={{ marginBottom: 32 }}>
        <p style={{ color: TEXT }}>
          Kontaa (&quot;we&quot;, &quot;us&quot;, or &quot;our&quot;) operates
          the <strong style={{ color: "#fff" }}>Kontaa</strong> mobile application and
          administration panel (collectively, the &quot;Service&quot;). This Privacy Policy
          explains what personal data we collect, why we collect it, how we use it, and your
          rights regarding that data, in compliance with Rwanda&apos;s Law No. 058/2021 of
          13/10/2021 on the Protection of Personal Data and Privacy.
        </p>
        <p style={{ color: TEXT }}>
          By using the Service you agree to the practices described in this Policy. If you do
          not agree, please discontinue use.
        </p>
      </section>

      <hr style={{ border: "none", borderTop: `1px solid ${BORDER}`, margin: "0 0 32px" }} />

      <Section title="1. Who We Are">
        <p style={{ color: TEXT }}>
          <strong style={{ color: "#fff" }}>Data Controller:</strong> Kontaa, Kigali, Rwanda.
          <br />
          <strong style={{ color: "#fff" }}>Contact:</strong>{" "}
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
        </p>
      </Section>

      <Section title="2. Data We Collect">
        <p style={{ color: TEXT }}>We collect only what is necessary to operate and improve the Service:</p>
        <ul style={ulStyle}>
          {[
            ["Account information", "name, email address, and role, provided when an administrator creates your account."],
            ["School / institution data", "school name, address, and configuration settings entered by administrators."],
            ["Stock and inventory records", "items, quantities, categories, and transaction history managed through the app."],
            ["Device and usage data", "device model, operating system version, app version, and crash reports collected automatically to diagnose technical issues."],
            ["Authentication tokens", "short-lived tokens stored locally on your device to keep your session active."],
          ].map(([bold, rest]) => (
            <li key={bold} style={{ marginBottom: 8, color: TEXT }}>
              <strong style={{ color: "#fff" }}>{bold}</strong> – {rest}
            </li>
          ))}
        </ul>
        <p style={{ color: TEXT }}>
          We do <strong style={{ color: "#fff" }}>not</strong> collect payment card numbers,
          national ID numbers, biometric data, or sensitive personal categories as defined
          under Rwandan law.
        </p>
      </Section>

      <Section title="3. How We Use Your Data">
        <ul style={ulStyle}>
          {[
            "To provide, maintain, and improve the Service.",
            "To authenticate users and protect accounts.",
            "To send essential service notifications (e.g., password reset).",
            "To generate aggregate, anonymised usage statistics.",
            "To comply with legal obligations.",
          ].map((item) => (
            <li key={item} style={{ marginBottom: 8, color: TEXT }}>{item}</li>
          ))}
        </ul>
        <p style={{ color: TEXT }}>
          We do not sell, rent, or share your personal data with third parties for marketing purposes.
        </p>
      </Section>

      <Section title="4. Legal Bases for Processing">
        <p style={{ color: TEXT }}>
          We process personal data under the following lawful bases (Art. 25, Law No. 058/2021):
        </p>
        <ul style={ulStyle}>
          {[
            ["Contract performance", "processing necessary to deliver the Service you or your institution subscribed to."],
            ["Legitimate interests", "security monitoring, fraud prevention, and service analytics."],
            ["Legal obligation", "where required by Rwandan law or a competent authority."],
          ].map(([bold, rest]) => (
            <li key={bold} style={{ marginBottom: 8, color: TEXT }}>
              <strong style={{ color: "#fff" }}>{bold}</strong> – {rest}
            </li>
          ))}
        </ul>
      </Section>

      <Section title="5. Data Retention">
        <p style={{ color: TEXT }}>
          We retain personal data for as long as your account is active or as needed to provide the
          Service. When an institution closes its account, personal data is deleted within{" "}
          <strong style={{ color: "#fff" }}>90 days</strong>, except where retention is required
          by law. Anonymised aggregate data may be kept indefinitely.
        </p>
      </Section>

      <Section title="6. Data Storage and Security">
        <p style={{ color: TEXT }}>
          Your data is stored on servers located in the European Union and/or Rwanda. We use
          industry-standard measures—including TLS encryption in transit and encryption at
          rest—to protect your information. Access is restricted to authorised personnel on a
          need-to-know basis.
        </p>
        <p style={{ color: TEXT }}>
          No method of transmission over the internet is 100 % secure. If you become aware of a
          security incident involving your account, please contact us immediately.
        </p>
      </Section>

      <Section title="7. Sharing of Data">
        <p style={{ color: TEXT }}>
          We may share data with trusted service providers who assist in operating the Service
          (e.g., cloud hosting, email delivery) under strict data-processing agreements. We require
          all processors to handle data in accordance with this Policy and applicable law.
        </p>
        <p style={{ color: TEXT }}>
          We may disclose data when required by law, court order, or to protect the rights,
          property, or safety of Kontaa, our users, or the public.
        </p>
      </Section>

      <Section title="8. Your Rights">
        <p style={{ color: TEXT }}>Under Law No. 058/2021 you have the right to:</p>
        <ul style={ulStyle}>
          {[
            ["Access", "request a copy of the personal data we hold about you."],
            ["Rectification", "ask us to correct inaccurate data."],
            ["Erasure", "request deletion of your data where no legal obligation requires us to keep it."],
            ["Restriction", "ask us to limit processing in certain circumstances."],
            ["Portability", "receive your data in a machine-readable format."],
            ["Objection", "object to processing based on legitimate interests."],
          ].map(([bold, rest]) => (
            <li key={bold} style={{ marginBottom: 8, color: TEXT }}>
              <strong style={{ color: "#fff" }}>{bold}</strong> – {rest}
            </li>
          ))}
        </ul>
        <p style={{ color: TEXT }}>
          To exercise any of these rights, email{" "}
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
          . We will respond within 30 days.
        </p>
      </Section>

      <Section title="9. Children's Privacy">
        <p style={{ color: TEXT }}>
          The Service is intended for use by school administrators and staff aged 18 and over. We
          do not knowingly collect personal data from children under 16. If you believe a child has
          provided us personal data, please contact us and we will delete it promptly.
        </p>
      </Section>

      <Section title="10. Cookies and Local Storage">
        <p style={{ color: TEXT }}>
          The mobile app does not use cookies. The web administration panel uses browser local
          storage solely to maintain your session and preferences (e.g., display theme). No
          tracking or advertising cookies are used.
        </p>
      </Section>

      <Section title="11. Changes to This Policy">
        <p style={{ color: TEXT }}>
          We may update this Policy from time to time. Material changes will be notified by email
          or an in-app banner at least 14 days before they take effect. The &quot;Last
          updated&quot; date at the top of this page always reflects the current version.
        </p>
      </Section>

      <Section title="12. Contact and Complaints">
        <p style={{ color: TEXT }}>
          For questions or concerns about this Policy, contact us at:
          <br />
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
        </p>
        <p style={{ color: TEXT }}>
          If you are not satisfied with our response, you have the right to lodge a complaint with
          the{" "}
          <a href="https://risa.gov.rw" target="_blank" rel="noopener noreferrer" style={linkStyle}>
            Rwanda Information Society Authority (RISA)
          </a>
          , which oversees data protection in Rwanda.
        </p>
      </Section>

      <footer style={{ marginTop: 48, paddingTop: 24, borderTop: `1px solid ${BORDER}`, color: FAINT, fontSize: 13 }}>
        © {new Date().getFullYear()} Kontaa. All rights reserved.
        <span style={{ margin: "0 8px", color: BORDER }}>·</span>
        <a href="/guide" style={linkStyle}>Update Guide</a>
      </footer>
    </main>
  );
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section style={{ marginBottom: 32 }}>
      <h2 style={{ fontSize: 18, fontWeight: 700, margin: "0 0 12px", color: "#fff" }}>{title}</h2>
      {children}
    </section>
  );
}

const mainStyle: React.CSSProperties = {
  fontFamily: "system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif",
  maxWidth: 760,
  margin: "0 auto",
  padding: "48px 24px 80px",
  lineHeight: 1.7,
};

const badgeStyle: React.CSSProperties = {
  display: "inline-block",
  background: BRAND,
  color: "#fff",
  fontWeight: 700,
  fontSize: 13,
  letterSpacing: "0.08em",
  textTransform: "uppercase",
  padding: "4px 12px",
  borderRadius: 4,
};

const ulStyle: React.CSSProperties = { paddingLeft: 20, margin: "8px 0 12px" };
const linkStyle: React.CSSProperties = { color: BRAND, textDecoration: "none" };
