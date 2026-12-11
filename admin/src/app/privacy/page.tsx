import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Privacy Policy – Kontaa",
  description: "How Kontaa collects, uses, and protects your personal data.",
};

export default function PrivacyPolicyPage() {
  return (
    <main
      style={{
        fontFamily:
          "system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif",
        maxWidth: 760,
        margin: "0 auto",
        padding: "48px 24px 80px",
        color: "var(--color-ink, #f1f5f9)",
        lineHeight: 1.7,
      }}
    >
      <div style={{ marginBottom: 40 }}>
        <span
          style={{
            display: "inline-block",
            background: "#ea580c",
            color: "#fff",
            fontWeight: 700,
            fontSize: 13,
            letterSpacing: "0.08em",
            textTransform: "uppercase",
            padding: "4px 12px",
            borderRadius: 4,
            marginBottom: 16,
          }}
        >
          Kontaa
        </span>
        <h1 style={{ fontSize: 32, fontWeight: 800, margin: "0 0 8px" }}>
          Privacy Policy
        </h1>
        <p style={{ color: "var(--color-ink-soft, #94a3b8)", fontSize: 14, margin: 0 }}>
          Effective date: 1 June 2025 &nbsp;·&nbsp; Last updated: 11 December
          2025
        </p>
      </div>

      <section style={{ marginBottom: 32 }}>
        <p>
          Kontaa (&quot;we&quot;, &quot;us&quot;, or &quot;our&quot;) operates
          the <strong>Kontaa</strong> mobile application and administration
          panel (collectively, the &quot;Service&quot;). This Privacy Policy
          explains what personal data we collect, why we collect it, how we use
          it, and your rights regarding that data, in compliance with
          Rwanda&apos;s Law No. 058/2021 of 13/10/2021 on the Protection of
          Personal Data and Privacy.
        </p>
        <p>
          By using the Service you agree to the practices described in this
          Policy. If you do not agree, please discontinue use.
        </p>
      </section>

      <Hr />

      <Section title="1. Who We Are">
        <p>
          <strong>Data Controller:</strong> Kontaa, Kigali, Rwanda.
          <br />
          <strong>Contact:</strong>{" "}
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
        </p>
      </Section>

      <Section title="2. Data We Collect">
        <p>
          We collect only what is necessary to operate and improve the Service:
        </p>
        <ul style={ulStyle}>
          <li>
            <strong>Account information</strong> – name, email address, and
            role, provided when an administrator creates your account.
          </li>
          <li>
            <strong>School / institution data</strong> – school name, address,
            and configuration settings entered by administrators.
          </li>
          <li>
            <strong>Stock and inventory records</strong> – items, quantities,
            categories, and transaction history managed through the app.
          </li>
          <li>
            <strong>Device and usage data</strong> – device model, operating
            system version, app version, and crash reports collected
            automatically to diagnose technical issues.
          </li>
          <li>
            <strong>Authentication tokens</strong> – short-lived tokens stored
            locally on your device to keep your session active.
          </li>
        </ul>
        <p>
          We do <strong>not</strong> collect payment card numbers, national ID
          numbers, biometric data, or sensitive personal categories as defined
          under Rwandan law.
        </p>
      </Section>

      <Section title="3. How We Use Your Data">
        <ul style={ulStyle}>
          <li>To provide, maintain, and improve the Service.</li>
          <li>To authenticate users and protect accounts.</li>
          <li>To send essential service notifications (e.g., password reset).</li>
          <li>To generate aggregate, anonymised usage statistics.</li>
          <li>To comply with legal obligations.</li>
        </ul>
        <p>We do not sell, rent, or share your personal data with third parties for marketing purposes.</p>
      </Section>

      <Section title="4. Legal Bases for Processing">
        <p>
          We process personal data under the following lawful bases (Art. 25,
          Law No. 058/2021):
        </p>
        <ul style={ulStyle}>
          <li>
            <strong>Contract performance</strong> – processing necessary to
            deliver the Service you or your institution subscribed to.
          </li>
          <li>
            <strong>Legitimate interests</strong> – security monitoring,
            fraud prevention, and service analytics.
          </li>
          <li>
            <strong>Legal obligation</strong> – where required by Rwandan law
            or a competent authority.
          </li>
        </ul>
      </Section>

      <Section title="5. Data Retention">
        <p>
          We retain personal data for as long as your account is active or as
          needed to provide the Service. When an institution closes its account,
          personal data is deleted within <strong>90 days</strong>, except where
          retention is required by law. Anonymised aggregate data may be kept
          indefinitely.
        </p>
      </Section>

      <Section title="6. Data Storage and Security">
        <p>
          Your data is stored on servers located in the European Union and/or
          Rwanda. We use industry-standard measures—including TLS encryption in
          transit and encryption at rest—to protect your information. Access is
          restricted to authorised personnel on a need-to-know basis.
        </p>
        <p>
          No method of transmission over the internet is 100 % secure. If you
          become aware of a security incident involving your account, please
          contact us immediately.
        </p>
      </Section>

      <Section title="7. Sharing of Data">
        <p>
          We may share data with trusted service providers who assist in
          operating the Service (e.g., cloud hosting, email delivery) under
          strict data-processing agreements. We require all processors to handle
          data in accordance with this Policy and applicable law.
        </p>
        <p>
          We may disclose data when required by law, court order, or to protect
          the rights, property, or safety of Kontaa, our users, or the public.
        </p>
      </Section>

      <Section title="8. Your Rights">
        <p>
          Under Law No. 058/2021 you have the right to:
        </p>
        <ul style={ulStyle}>
          <li>
            <strong>Access</strong> – request a copy of the personal data we
            hold about you.
          </li>
          <li>
            <strong>Rectification</strong> – ask us to correct inaccurate data.
          </li>
          <li>
            <strong>Erasure</strong> – request deletion of your data where no
            legal obligation requires us to keep it.
          </li>
          <li>
            <strong>Restriction</strong> – ask us to limit processing in certain
            circumstances.
          </li>
          <li>
            <strong>Portability</strong> – receive your data in a
            machine-readable format.
          </li>
          <li>
            <strong>Objection</strong> – object to processing based on
            legitimate interests.
          </li>
        </ul>
        <p>
          To exercise any of these rights, email{" "}
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
          . We will respond within 30 days.
        </p>
      </Section>

      <Section title="9. Children's Privacy">
        <p>
          The Service is intended for use by school administrators and staff
          aged 18 and over. We do not knowingly collect personal data from
          children under 16. If you believe a child has provided us personal
          data, please contact us and we will delete it promptly.
        </p>
      </Section>

      <Section title="10. Cookies and Local Storage">
        <p>
          The mobile app does not use cookies. The web administration panel uses
          browser local storage solely to maintain your session and preferences
          (e.g., display theme). No tracking or advertising cookies are used.
        </p>
      </Section>

      <Section title="11. Changes to This Policy">
        <p>
          We may update this Policy from time to time. Material changes will be
          notified by email or an in-app banner at least 14 days before they
          take effect. The &quot;Last updated&quot; date at the top of this page
          always reflects the current version.
        </p>
      </Section>

      <Section title="12. Contact and Complaints">
        <p>
          For questions or concerns about this Policy, contact us at:
          <br />
          <a href="mailto:support@kontaa.kaascan.com" style={linkStyle}>
            support@kontaa.kaascan.com
          </a>
        </p>
        <p>
          If you are not satisfied with our response, you have the right to
          lodge a complaint with the{" "}
          <a
            href="https://risa.gov.rw"
            target="_blank"
            rel="noopener noreferrer"
            style={linkStyle}
          >
            Rwanda Information Society Authority (RISA)
          </a>
          , which oversees data protection in Rwanda.
        </p>
      </Section>

      <footer
        style={{
          marginTop: 48,
          paddingTop: 24,
          borderTop: "1px solid var(--color-line, #334155)",
          color: "var(--color-ink-faint, #64748b)",
          fontSize: 13,
        }}
      >
        © {new Date().getFullYear()} Kontaa. All rights reserved.
      </footer>
    </main>
  );
}

function Hr() {
  return (
    <hr style={{ border: "none", borderTop: "1px solid var(--color-line, #334155)", margin: "0 0 32px" }} />
  );
}

function Section({
  title,
  children,
}: {
  title: string;
  children: React.ReactNode;
}) {
  return (
    <section style={{ marginBottom: 32 }}>
      <h2
        style={{
          fontSize: 18,
          fontWeight: 700,
          margin: "0 0 12px",
          color: "var(--color-ink, #f1f5f9)",
        }}
      >
        {title}
      </h2>
      {children}
    </section>
  );
}

const ulStyle: React.CSSProperties = {
  paddingLeft: 20,
  margin: "8px 0 12px",
};

const linkStyle: React.CSSProperties = {
  color: "#ea580c",
  textDecoration: "none",
};
