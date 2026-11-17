import { ArrowUpRight } from "lucide-react";

import Reveal from "@/components/Reveal";

const QUESTIONS = [
  {
    q: "Does Kontaa work without internet?",
    a: "Yes. Kontaa writes every action to the device first, so receiving, issuing and approving all work offline. When the school server is reachable again, the changes sync in the background.",
  },
  {
    q: "Which devices can run it?",
    a: "Kontaa is built with Flutter and runs on Windows and Android, with desktop builds for Linux and macOS from the same codebase. The interface is the same wherever the storekeeper signs in.",
  },
  {
    q: "How do schools renew a licence?",
    a: "With MTN MoMo or Airtel Money. Once the payment is confirmed, the licence activates itself — there is no support call and no waiting for a key to arrive by email.",
  },
  {
    q: "Where does our stock data live?",
    a: "On your school's server and on the school's devices. The licence key is signed and checked on the device, so verification never sends your data anywhere.",
  },
  {
    q: "Can different staff have different access?",
    a: "Yes. Administrators, storekeepers and department approvers each get the screens they need. Requisitions follow your approval chain, and sensitive actions are recorded in the audit trail.",
  },
  {
    q: "Do we have to reinstall to get updates?",
    a: "No. Kontaa updates itself when a new build is published, so the school keeps working through the change.",
  },
];

const FAQ_SCHEMA = {
  "@context": "https://schema.org",
  "@type": "FAQPage",
  mainEntity: QUESTIONS.map(({ q, a }) => ({
    "@type": "Question",
    name: q,
    acceptedAnswer: {
      "@type": "Answer",
      text: a,
    },
  })),
};

export default function Faq() {
  return (
    <section id="faq" className="section scroll-mt-20 border-t border-line bg-surface">
      <script
        type="application/ld+json"
        dangerouslySetInnerHTML={{ __html: JSON.stringify(FAQ_SCHEMA).replace(/</g, "\\u003c") }}
      />
      <div className="shell">
        <div className="grid grid-cols-1 gap-10 lg:grid-cols-12 lg:gap-16">
          <Reveal className="lg:col-span-4">
            <span className="eyebrow eyebrow--dark">Questions</span>
            <h2 className="heading mt-5">
              Straight
              <br />
              <span className="text-brand-blue">answers.</span>
            </h2>
            <p className="lede mt-5 max-w-xs text-[16px]">
              If it is not here, the team is one message away.
            </p>
            <a
              href="#contact"
              className="mt-6 inline-flex items-center gap-2 border-b border-ink pb-1 text-[14px] font-extrabold text-ink transition-colors hover:border-brand-blue hover:text-brand-blue"
            >
              Talk to us
              <ArrowUpRight size={15} aria-hidden="true" />
            </a>
          </Reveal>

          <div className="lg:col-span-8">
            {QUESTIONS.map((item, index) => (
              <Reveal key={item.q} delay={index * 50}>
                <details className="faq-item">
                  <summary>{item.q}</summary>
                  <p className="faq-item__body">{item.a}</p>
                </details>
              </Reveal>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}
