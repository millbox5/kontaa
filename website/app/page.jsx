import ContactCta from "@/components/ContactCta";
import Faq from "@/components/Faq";
import Features from "@/components/Features";
import Footer from "@/components/Footer";
import Header from "@/components/Header";
import Hero from "@/components/Hero";
import Licence from "@/components/Licence";
import Marquee from "@/components/Marquee";
import Offline from "@/components/Offline";
import ProductTour from "@/components/ProductTour";

const SITE_URL = process.env.NEXT_PUBLIC_SITE_URL || "https://kontaa.service.kaascan.com";

const STRUCTURED_DATA = {
  "@context": "https://schema.org",
  "@graph": [
    {
      "@type": "Organization",
      "@id": `${SITE_URL}/#organization`,
      name: "Kontaa",
      url: SITE_URL,
      logo: {
        "@type": "ImageObject",
        url: `${SITE_URL}/app-icon.png`,
        width: 512,
        height: 512,
      },
      description:
        "Kontaa builds offline-first school stock management software for Rwandan schools.",
    },
    {
      "@type": "WebSite",
      "@id": `${SITE_URL}/#website`,
      url: SITE_URL,
      name: "Kontaa",
      description:
        "Offline-first school stock management for Rwandan schools: inventory, stock movements, requisitions and reports.",
      inLanguage: "en",
      publisher: { "@id": `${SITE_URL}/#organization` },
    },
    {
      "@type": "SoftwareApplication",
      "@id": `${SITE_URL}/#software`,
      name: "Kontaa",
      url: SITE_URL,
      applicationCategory: "BusinessApplication",
      applicationSubCategory: "School stock management",
      operatingSystem: "Windows, Android, Linux, macOS",
      inLanguage: "en",
      description:
        "Kontaa is an offline-first school stock management system for Rwandan schools. It records every item, movement and requisition on the device, syncs to the school server when available, and verifies its licence offline.",
      image: `${SITE_URL}/og.png`,
      screenshot: [
        `${SITE_URL}/screenshots/02-dashboard.webp`,
        `${SITE_URL}/screenshots/03-inventory.webp`,
        `${SITE_URL}/screenshots/04-stock-movements.webp`,
        `${SITE_URL}/screenshots/06-reports.webp`,
      ],
      featureList: [
        "Inventory register with categories, departments and stock value",
        "Receive and issue stock with a full movement history",
        "Requisition approval chain for staff and departments",
        "PDF and Excel reports for any term or year",
        "Offline-first sync with the school server",
        "Ed25519 licence keys verified on the device",
        "Role-based access and an audit trail",
        "Licence renewal with MTN MoMo and Airtel Money",
      ],
      publisher: { "@id": `${SITE_URL}/#organization` },
    },
    {
      "@type": "WebPage",
      "@id": `${SITE_URL}/#webpage`,
      url: SITE_URL,
      name: "Kontaa — School Stock Management for Rwandan Schools",
      description:
        "Offline-first school stock management for Rwandan schools. Track inventory, issue supplies, approve requisitions and export reports — even without internet.",
      isPartOf: { "@id": `${SITE_URL}/#website` },
      about: { "@id": `${SITE_URL}/#software` },
      primaryImageOfPage: `${SITE_URL}/og.png`,
      inLanguage: "en",
    },
  ],
};

export default function HomePage() {
  return (
    <>
      <script
        type="application/ld+json"
        dangerouslySetInnerHTML={{ __html: JSON.stringify(STRUCTURED_DATA).replace(/</g, "\\u003c") }}
      />
      <a
        href="#main"
        className="sr-only-focusable fixed left-4 top-4 z-[100] bg-brand-green px-4 py-2 text-[13px] font-extrabold text-[#0b1404]"
      >
        Skip to content
      </a>
      <Header />
      <main id="main">
        <Hero />
        <Marquee />
        <Features />
        <ProductTour />
        <Offline />
        <Licence />
        <Faq />
        <ContactCta />
      </main>
      <Footer />
    </>
  );
}
