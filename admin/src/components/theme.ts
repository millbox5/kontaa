/**
 * Theme mode and token overrides, kept per browser.
 *
 * Mode is one of light / dim / dark / system ("dark" is the default and needs
 * no attribute). Overrides are the values saved on the Theme settings page,
 * written as inline custom properties on <html> so they win over the
 * stylesheet. Both are applied by THEME_BOOT_SCRIPT before the first paint.
 */

export type ThemeMode = "app" | "light" | "dim" | "dark" | "system";
export type DoodleTarget = "none" | "background" | "sidebar" | "both";
export type BackgroundTheme = "grid" | "topography" | "aurora" | "none";

export const MODE_KEY = "kontaa-admin-theme";
export const TOKENS_KEY = "kontaa-admin-tokens";
export const DOODLE_KEY = "kontaa-admin-doodle";
export const BG_KEY = "kontaa-admin-bg";

// "dark" is the default and is the only mode stored as no key; "dim" is the
// attribute-less base :root. Everything else is stored so an explicit choice
// always wins over the default.
export const THEME_BOOT_SCRIPT = `try{var m=localStorage.getItem("${MODE_KEY}")||"dark";var r=m==="system"?(matchMedia("(prefers-color-scheme: light)").matches?"light":"dim"):m;if(r!=="dim")document.documentElement.dataset.theme=r;var d=localStorage.getItem("${DOODLE_KEY}")||"none";if(d!=="none")document.documentElement.dataset.doodle=d;var t=JSON.parse(localStorage.getItem("${TOKENS_KEY}")||"{}");for(var k in t){if(/^--th-[a-z0-9-]+$/.test(k))document.documentElement.style.setProperty(k,String(t[k]))}}catch(e){}`;

export function readMode(): ThemeMode {
  try {
    const value = localStorage.getItem(MODE_KEY);
    if (
      value === "app" ||
      value === "light" ||
      value === "dim" ||
      value === "dark" ||
      value === "system"
    )
      return value;
  } catch {
    // Storage blocked: the default stands.
  }
  return "dark";
}

export function resolveMode(mode: ThemeMode): "app" | "light" | "dim" | "dark" {
  if (mode !== "system") return mode;
  return window.matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dim";
}

export function applyMode(mode: ThemeMode) {
  const resolved = resolveMode(mode);
  if (resolved === "dim") delete document.documentElement.dataset.theme;
  else document.documentElement.dataset.theme = resolved;
  try {
    if (mode === "dark") localStorage.removeItem(MODE_KEY);
    else localStorage.setItem(MODE_KEY, mode);
  } catch {
    // Private windows: the choice lasts for this page only.
  }
  window.dispatchEvent(new Event("kontaa-theme"));
}

export function readDoodle(): DoodleTarget {
  try {
    const value = localStorage.getItem(DOODLE_KEY);
    if (value === "background" || value === "sidebar" || value === "both") return value;
  } catch {
    // Storage blocked: doodles stay off.
  }
  return "none";
}

export function applyDoodle(target: DoodleTarget) {
  if (target === "none") delete document.documentElement.dataset.doodle;
  else document.documentElement.dataset.doodle = target;
  try {
    if (target === "none") localStorage.removeItem(DOODLE_KEY);
    else localStorage.setItem(DOODLE_KEY, target);
  } catch {
    // Private windows: the choice lasts for this page only.
  }
  window.dispatchEvent(new Event("kontaa-theme"));
}

export function readOverrides(): Record<string, string> {
  try {
    const raw = JSON.parse(localStorage.getItem(TOKENS_KEY) ?? "{}") as Record<string, unknown>;
    const clean: Record<string, string> = {};
    for (const [key, value] of Object.entries(raw)) {
      if (/^--th-[a-z0-9-]+$/.test(key) && typeof value === "string") clean[key] = value;
    }
    return clean;
  } catch {
    return {};
  }
}

export function saveOverrides(values: Record<string, string>) {
  try {
    if (Object.keys(values).length === 0) localStorage.removeItem(TOKENS_KEY);
    else localStorage.setItem(TOKENS_KEY, JSON.stringify(values));
  } catch {
    // Storage blocked: the values stay applied for this page.
  }
}

/** Sets (or clears, with null) one inline token on <html>. */
export function setToken(name: string, value: string | null) {
  if (value === null || value === "") document.documentElement.style.removeProperty(name);
  else document.documentElement.style.setProperty(name, value);
}

export function readBackground(): BackgroundTheme {
  try {
    const v = localStorage.getItem(BG_KEY);
    if (v === "grid" || v === "topography" || v === "aurora" || v === "none") return v;
  } catch {}
  return "grid";
}

export function saveBackground(theme: BackgroundTheme) {
  try {
    if (theme === "grid") localStorage.removeItem(BG_KEY);
    else localStorage.setItem(BG_KEY, theme);
  } catch {}
  window.dispatchEvent(new Event("kontaa-bg"));
}

/** The value the stylesheet gives a token for the current mode, ignoring overrides. */
export function stylesheetValue(name: string): string {
  const root = document.documentElement;
  const inline = root.style.getPropertyValue(name);
  if (inline) root.style.removeProperty(name);
  const value = getComputedStyle(root).getPropertyValue(name).trim();
  if (inline) root.style.setProperty(name, inline);
  return value;
}
