import type { NextConfig } from "next";

/**
 * Production shape for the panel.
 *
 * `standalone` is what the Dockerfile copies: a self-contained server, with no
 * `node_modules` walk to do at runtime.
 *
 * The Content-Security-Policy restricts framing, forms and objects but says
 * nothing about scripts, and that is deliberate: this Next version offers no way
 * to nonce its own inline payload, so a `script-src` policy would either break
 * the page or have to allow 'unsafe-inline' — a header that looks like hardening
 * and is neither.
 */
const nextConfig: NextConfig = {
  experimental: {
    agentUpgrade: "security",
  },
  // Dev only: allow the dev server to be reached from this LAN address (e.g.
  // opening the panel from another device on the network). Next blocks
  // cross-origin dev requests otherwise. Ignored in production builds.
  allowedDevOrigins: ["192.168.1.150"],
  // Every page reads the session cookie and asks PocketBase for data, so there
  // is no build-time render to cache; leaving `cacheComponents` on makes the
  // build try to prerender a page that can only be answered at request time.
  // (`partialPrefetching`, the template's companion setting, requires it.)
  cacheComponents: false,
  output: "standalone",
  // The PocketBase SDK is required at runtime on the server. Bundling it can
  // disturb its own fetch and FormData handling and buys nothing here.
  serverExternalPackages: ["pocketbase"],
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          // The panel is framed by nothing and embeds nothing.
          { key: "X-Frame-Options", value: "DENY" },
          {
            key: "Content-Security-Policy",
            value: "frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'",
          },
          { key: "Referrer-Policy", value: "no-referrer" },
          { key: "X-Content-Type-Options", value: "nosniff" },
          {
            key: "Permissions-Policy",
            value: "camera=(), microphone=(), geolocation=(), payment=()",
          },
          // A licence key and a user list both belong out of a shared cache and
          // out of the browser's back-forward store.
          { key: "Cache-Control", value: "no-store" },
        ],
      },
    ];
  },
};

export default nextConfig;
