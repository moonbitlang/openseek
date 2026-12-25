// build.mjs stages the pinned packages and invokes a verified standalone
// esbuild binary to expose one shape shared by Desktop and Browser.
import { Terminal } from "@xterm/xterm";
import { FitAddon } from "@xterm/addon-fit";
import { WebLinksAddon } from "@xterm/addon-web-links";
import { WebglAddon } from "@xterm/addon-webgl";
import { WebFontsAddon, loadFonts } from "@xterm/addon-web-fonts";

const unquoteFont = (name) =>
  name.length >= 2 &&
  ((name[0] === '"' && name[name.length - 1] === '"') ||
    (name[0] === "'" && name[name.length - 1] === "'"))
    ? name.slice(1, -1)
    : name;

// Match only web font families registered in `document.fonts` from a CSS
// `font-family` stack so system fallback names never reject `loadFonts()` and
// unrelated page fonts (e.g. CJK UI subsets) are never eagerly fetched.
const matchWebFonts = (fontFamily) => {
  const fonts = globalThis.document?.fonts;
  if (!fonts || !fontFamily) return { families: [], hasUnloaded: false };
  const requested = fontFamily
    .split(",")
    .map((part) => unquoteFont(part.trim()))
    .filter(Boolean);
  if (requested.length === 0) return { families: [], hasUnloaded: false };
  const byFamily = new Map();
  for (const face of fonts) {
    const name = unquoteFont(String(face.family || "").trim());
    if (!name) continue;
    const list = byFamily.get(name);
    if (list) list.push(face);
    else byFamily.set(name, [face]);
  }
  const families = [];
  const seen = new Set();
  let hasUnloaded = false;
  for (const name of requested) {
    if (seen.has(name)) continue;
    seen.add(name);
    const faces = byFamily.get(name);
    if (!faces) continue;
    families.push(name);
    if (faces.some((face) => face.status !== "loaded")) hasUnloaded = true;
  }
  return { families, hasUnloaded };
};

const preloadWebFonts = async (fontFamily) => {
  try {
    const fonts = globalThis.document?.fonts;
    if (!fonts) return;
    if (fonts.ready) await fonts.ready;
    const { families } = matchWebFonts(fontFamily);
    if (families.length > 0) await loadFonts(families);
  } catch {
    // Best-effort: never block terminal mounting if a web font fails to load.
  }
};

// Attach with `initialRelayout = false` so preloaded fonts do not flush the
// WebGL glyph atlas on every tab mount; trigger one deferred `relayout()` only
// when a matching FontFace is still unloaded.
const attachWebFonts = (term, fontFamily, onRelayout) => {
  const addon = new WebFontsAddon(false);
  term.loadAddon(addon);
  if (matchWebFonts(fontFamily).hasUnloaded) {
    Promise.resolve(addon.relayout()).then(
      () => onRelayout?.(),
      () => {},
    );
  }
  return addon;
};

const writeBase64 = (term, b64, done) => {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  term.write(out, () => done(out.length));
};

globalThis.__openseek_xterm = {
  Terminal,
  FitAddon,
  WebLinksAddon,
  WebglAddon,
  WebFontsAddon,
  loadFonts,
  preloadWebFonts,
  attachWebFonts,
  writeBase64,
};
