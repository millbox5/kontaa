export default function manifest() {
  return {
    name: "Kontaa — School stock, under control",
    short_name: "Kontaa",
    description:
      "Offline-first school stock management for Rwandan schools. Inventory, movements, requisitions and reports.",
    start_url: "/",
    display: "standalone",
    background_color: "#05050e",
    theme_color: "#05050e",
    lang: "en",
    icons: [
      {
        src: "/app-icon.png",
        sizes: "512x512",
        type: "image/png",
        purpose: "any",
      },
    ],
  };
}
