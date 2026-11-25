// Pure helpers of the web driver: text, boxes, coordinates, the profile's
// viewport, the navigation rule, the option picker, the file chooser's pick,
// the names and sizes of downloads, and the PNG header. No dependencies, no
// browser: test/unit.test.mjs covers every one of them.

// normalizeText(s) — private-use glyphs (icon fonts) dropped, every run of
// whitespace (NBSP included) collapsed to one space, trimmed.
export function normalizeText(s) {
  if (s === null || s === undefined) return '';
  return String(s)
    .replace(/\p{Co}/gu, '')
    .replace(/\s+/gu, ' ')
    .trim();
}

// clip(box, viewport) — the part of [x1, y1, x2, y2] inside the viewport.
function clip(box, viewport) {
  const [x1, y1, x2, y2] = box;
  return [Math.max(0, x1), Math.max(0, y1), Math.min(viewport.width, x2), Math.min(viewport.height, y2)];
}

// formatHints(units, { mode, ratio, viewport }) — the persona's aiming aid, in
// the Android driver's line format and in screenshot px. Boxes come in CSS px
// and are clipped to the viewport first; a unit with no text left (no label
// either, in full mode) or no area is dropped.
export function formatHints(units, { mode, ratio, viewport }) {
  if (mode === 'none') return '';
  const lines = [];
  for (const u of units) {
    const text = normalizeText(u.text);
    const label = mode === 'full' ? normalizeText(u.label) : '';
    if (text === '' && label === '') continue;
    const c = clip(u.box, viewport);
    if (!(c[2] > c[0] && c[3] > c[1])) continue;
    const b = c.map((v) => Math.round(v * ratio));
    if (!(b[2] > b[0] && b[3] > b[1])) continue;
    let line = text !== '' ? `"${text}"` : '';
    if (label !== '') line += `${line !== '' ? ' ' : ''}(etykieta dostępności: "${label}")`;
    lines.push(`- ${line} @ [${b[0]},${b[1]} - ${b[2]},${b[3]}]`);
  }
  return lines.join('\n');
}

const flat = (s) => String(s ?? '').replace(/[\t\r\n]/g, ' ');

// formatNodesTsv(nodes) — ui_nodes' lines: clickable, x1, y1, x2, y2, text,
// label, tab-separated, in CSS px.
export function formatNodesTsv(nodes) {
  return nodes
    .map((n) => [n.clickable ? 1 : 0, ...n.box.map((v) => Math.round(v)), flat(n.text), flat(n.label)].join('\t'))
    .join('\n');
}

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

// shotToCss(x, y, { ratio, width, height }) — a point of the screenshot in the
// page's CSS px (ratio = css_w / png_w), kept inside the viewport.
export function shotToCss(x, y, { ratio, width, height }) {
  return { x: clamp(x * ratio, 0, width - 1), y: clamp(y * ratio, 0, height - 1) };
}

// profileViewport(base, fontScale, shotWidth) — the context's viewport, screen
// and scale factor for a font scale: the page gets fontScale times fewer CSS
// px (it reflows, like a browser zoom), and the screenshot stays shotWidth
// wide at any scale.
export function profileViewport(base, fontScale, shotWidth) {
  const f = Number(fontScale) > 0 ? Number(fontScale) : 1;
  const scale = (s) => ({ width: Math.round(s.width / f), height: Math.round(s.height / f) });
  const viewport = scale(base.viewport);
  const screen = scale(base.screen ?? base.viewport);
  return { viewport, screen, deviceScaleFactor: shotWidth / viewport.width };
}

function originOf(u) {
  try {
    const o = new URL(u).origin;
    return o === 'null' ? null : o;
  } catch {
    return null;
  }
}

// navAllowed(url, appUrl, allowedOrigins) — may a top-level navigation go to
// url? APP_URL's origin, the allowed origins and about:blank only.
export function navAllowed(url, appUrl, allowedOrigins = []) {
  if (url === 'about:blank') return true;
  let u;
  try {
    u = new URL(url);
  } catch {
    return false;
  }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
  const allowed = [originOf(appUrl), ...allowedOrigins.map(originOf)].filter(Boolean);
  return allowed.includes(u.origin);
}

// pickOption(options, text) — the option a typed text means: an exact match
// (ignoring case) on the label or the value, else a label prefix, else a value
// prefix; null for none.
export function pickOption(options, text) {
  const t = String(text ?? '').trim().toLowerCase();
  if (t === '') return null;
  const low = (s) => String(s ?? '').trim().toLowerCase();
  return (
    options.find((o) => low(o.label) === t || low(o.value) === t) ??
    options.find((o) => low(o.label).startsWith(t)) ??
    options.find((o) => low(o.value).startsWith(t)) ??
    null
  );
}

// pickFile(names, text) — the file a typed text means in a file chooser: an
// exact match, else the only name equal ignoring case, else the only name
// that contains the text ignoring case; null for none or more than one. Both
// sides are compared NFC-normalized (macOS may hand back NFD names), and the
// element of names itself is returned, so the text never becomes a path.
export function pickFile(names, text) {
  const t = String(text ?? '').trim().normalize('NFC');
  if (t === '') return null;
  const list = names.map((n) => ({ n, c: String(n).normalize('NFC') }));
  const exact = list.find((x) => x.c === t);
  if (exact) return exact.n;
  const tl = t.toLowerCase();
  const only = (xs) => (xs.length === 1 ? xs[0].n : null);
  const equal = list.filter((x) => x.c.toLowerCase() === tl);
  if (equal.length) return only(equal);
  return only(list.filter((x) => x.c.toLowerCase().includes(tl)));
}

// splitExt(name) — [stem, ".ext"] at the last dot; a name with no dot (or
// only a leading one) has no extension.
function splitExt(name) {
  const i = name.lastIndexOf('.');
  return i > 0 ? [name.slice(0, i), name.slice(i)] : [name, ''];
}

// safeFileName(s) — a name a download can be written under in a directory:
// what follows the last / or \, control characters removed, leading dots
// stripped (no hidden files, no "."/".."), at most 200 characters with the
// extension kept; "download" when nothing is left.
export function safeFileName(s) {
  let n = String(s ?? '')
    .split(/[/\\]/)
    .pop()
    .replace(/\p{Cc}/gu, '')
    .trim()
    .replace(/^\.+/, '')
    .trim();
  if (n === '') return 'download';
  if (n.length > 200) {
    let [stem, ext] = splitExt(n);
    if (ext.length > 20) [stem, ext] = [n, ''];
    n = stem.slice(0, 200 - ext.length) + ext;
  }
  return n;
}

// uniqueName(name, taken) — name when no name in taken is the same ignoring
// case and Unicode form (macOS file systems ignore both), else
// "<stem> (n)<.ext>" with the lowest free n; only the last extension is split.
export function uniqueName(name, taken) {
  const key = (s) => String(s).normalize('NFC').toLowerCase();
  const used = new Set([...taken].map(key));
  if (!used.has(key(name))) return name;
  const [stem, ext] = splitExt(name);
  for (let i = 1; ; i++) {
    const c = `${stem} (${i})${ext}`;
    if (!used.has(key(c))) return c;
  }
}

// formatBytes(n) — a size as a person reads it: "<n> B", whole kB, then MB
// and GB with one decimal; null for anything but a number of 0 or more.
export function formatBytes(n) {
  if (typeof n !== 'number' || !Number.isFinite(n) || n < 0) return null;
  if (n < 1024) return `${n} B`;
  const kb = Math.round(n / 1024);
  if (kb < 1024) return `${kb} kB`;
  const mb = (n / 1024 ** 2).toFixed(1);
  if (Number(mb) < 1024) return `${mb} MB`;
  return `${(n / 1024 ** 3).toFixed(1)} GB`;
}

const PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

// pngSize(buf) — width and height from a PNG's IHDR; null for anything else.
export function pngSize(buf) {
  if (!buf || buf.length < 24) return null;
  for (let i = 0; i < 8; i++) if (buf[i] !== PNG_SIGNATURE[i]) return null;
  if (buf.toString('ascii', 12, 16) !== 'IHDR') return null;
  return { width: buf.readUInt32BE(16), height: buf.readUInt32BE(20) };
}
