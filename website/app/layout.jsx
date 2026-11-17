import "./globals.css";

const SITE_URL = process.env.NEXT_PUBLIC_SITE_URL || "https://kontaa.service.kaascan.com";

const TITLE = "Kontaa — School Stock Management for Rwandan Schools";
const DESCRIPTION =
  "Offline-first school stock management for Rwandan schools. Track inventory, issue supplies, approve requisitions and export reports — even without internet.";

export const metadata = {
  metadataBase: new URL(SITE_URL),
  title: {
    default: TITLE,
    template: "%s · Kontaa",
  },
  description: DESCRIPTION,
  applicationName: "Kontaa",
  category: "Education software",
  keywords: [
    "Kontaa",
    "school stock management Rwanda",
    "school inventory system Rwanda",
    "stock management system for schools",
    "Rwandan Schools Stock Management System",
    "offline inventory management",
    "school storekeeper software",
    "requisition approval software",
    "school supplies inventory",
    "MTN MoMo licence renewal",
  ],
  authors: [{ name: "Kontaa" }],
  creator: "Kontaa",
  publisher: "Kontaa",
  alternates: {
    canonical: "/",
  },
  robots: {
    index: true,
    follow: true,
    googleBot: {
      index: true,
      follow: true,
      "max-image-preview": "large",
      "max-snippet": -1,
      "max-video-preview": -1,
    },
  },
  openGraph: {
    type: "website",
    locale: "en_RW",
    title: TITLE,
    description:
      "Track every item, receive and issue stock, approve requisitions and print reports. Built for Rwandan schools, online or offline.",
    url: "/",
    siteName: "Kontaa",
    images: [
      {
        url: "/og.png",
        width: 1200,
        height: 630,
        alt: "Kontaa — offline-first school stock management for Rwandan schools",
      },
    ],
  },
  twitter: {
    card: "summary_large_image",
    title: TITLE,
    description:
      "Offline-first school stock management for Rwandan schools. Inventory, movements, requisitions and reports.",
    images: ["/og.png"],
  },
  icons: {
    icon: [{ url: "/app-icon.png", sizes: "512x512", type: "image/png" }],
    shortcut: "/app-icon.png",
    apple: [{ url: "/app-icon.png", sizes: "512x512", type: "image/png" }],
  },
  appleWebApp: {
    capable: true,
    title: "Kontaa",
    statusBarStyle: "black-translucent",
  },
  formatDetection: {
    telephone: false,
    address: false,
    email: false,
  },
  other: {
    "geo.region": "RW",
    "geo.placename": "Rwanda",
  },
};

export const viewport = {
  themeColor: "#05050e",
  colorScheme: "light",
  width: "device-width",
  initialScale: 1,
};

export default function RootLayout({ children }) {
  return (
    <html lang="en">
      <head>
        <link
          rel="preload"
          href="/fonts/SpaceGrotesk-Bold.woff"
          as="font"
          type="font/woff"
          crossOrigin="anonymous"
        />
        <link
          rel="preload"
          href="/fonts/Gilroy-Light.otf"
          as="font"
          type="font/otf"
          crossOrigin="anonymous"
        />
      </head>
      <body>{children}</body>
    </html>
  );
}
