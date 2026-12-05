// The in-page collectors of the web driver. Each function here is handed to
// page.evaluate, so it must be self-contained: no imports, no closures over
// module scope, nothing but the page's own DOM.

// collectUnits({ labels }) — what is visible on the page now, as units of text
// in document order: { text, label, box: [x1, y1, x2, y2], clickable } in CSS
// px of the viewport.
//
// A unit is the nearest interactive or non-inline ancestor of a text. It counts
// only when it is rendered and visible (checkVisibility with opacity and
// visibility), intersects the viewport, and is what elementFromPoint finds at
// the centre of its visible part, so text under a modal or behind a sticky
// header is left out. Form controls give their value (a select its chosen
// label, a password bullets) or their placeholder. Open shadow roots are
// walked; iframes are not. No id, class, data-* or title ever leaves the page.
// With labels, elements that have only an accessibility label (aria-label,
// alt, aria-labelledby) are units too, with an empty text.
export function collectUnits({ labels }) {
  // By local name, lower-cased: SVG elements keep their case (an icon's
  // <style>.cls-1{…}</style>, <title>, <desc>), HTML ones are upper-case in
  // tagName. An SVG <text> is drawn, so it stays.
  const SKIP = new Set(['option', 'script', 'style', 'template', 'noscript', 'iframe', 'head', 'datalist', 'title', 'desc', 'metadata']);
  const INTERACTIVE =
    'a[href],button,input,select,textarea,summary,label,[role=button],[role=link],[role=checkbox],[role=radio],' +
    '[role=tab],[role=menuitem],[role=option],[role=switch],[role=combobox],[role=textbox],[onclick],[tabindex]:not([tabindex^="-"])';
  // An icon font draws its ligature words as pictures: the person sees a cart,
  // never the word "shopping_cart". A leaf element set in one is no text.
  const ICON_FONT = /\bmaterial[ -]?(icons|symbols)\b|\bicons?\b/i;
  const isIconGlyph = (el) => el.childElementCount === 0 && ICON_FONT.test(getComputedStyle(el).fontFamily);
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  const units = [];
  const byEl = new Map();

  const isInteractive = (el) => el.matches(INTERACTIVE);
  const parentOf = (n) => n.parentElement || (n.parentNode && n.parentNode.host) || null;
  const unitElementOf = (start) => {
    for (let el = start; el; el = parentOf(el)) {
      if (isInteractive(el)) return el;
      const d = getComputedStyle(el).display;
      if (d !== 'inline' && d !== 'contents') return el;
    }
    return null;
  };
  const unitFor = (el) => {
    let u = byEl.get(el);
    if (!u) {
      u = { el, parts: [], texts: [], label: '' };
      byEl.set(el, u);
      units.push(u);
    }
    return u;
  };
  const labelOf = (el) => {
    const aria = el.getAttribute('aria-label');
    if (aria && aria.trim()) return aria;
    const ids = el.getAttribute('aria-labelledby');
    if (ids) {
      const root = el.getRootNode();
      const t = ids
        .split(/\s+/)
        .map((id) => (root.getElementById ? root.getElementById(id) : document.getElementById(id)))
        .filter(Boolean)
        .map((n) => n.textContent)
        .join(' ');
      if (t.trim()) return t;
    }
    if (el.tagName === 'IMG' || (el.tagName === 'INPUT' && el.type === 'image')) {
      const alt = el.getAttribute('alt');
      if (alt && alt.trim()) return alt;
    }
    return '';
  };
  const controlText = (el) => {
    if (el.tagName === 'SELECT') {
      const o = el.selectedOptions && el.selectedOptions[0];
      return o ? o.label || o.textContent : '';
    }
    if (el.tagName === 'TEXTAREA') return el.value || el.placeholder || '';
    const t = (el.type || 'text').toLowerCase();
    if (['hidden', 'checkbox', 'radio', 'file', 'range', 'color', 'image'].includes(t)) return '';
    if (['button', 'submit', 'reset'].includes(t)) return el.value || '';
    if (t === 'password') return el.value ? '•'.repeat(el.value.length) : el.placeholder || '';
    return el.value || el.placeholder || '';
  };

  const walk = (node) => {
    for (let n = node.firstChild; n; n = n.nextSibling) {
      if (n.nodeType === Node.TEXT_NODE) {
        if (!n.data.trim()) continue;
        const el = unitElementOf(n.parentElement || (n.parentNode && n.parentNode.host));
        if (el) {
          const u = unitFor(el);
          u.parts.push(n.data);
          u.texts.push(n);
        }
        continue;
      }
      if (n.nodeType !== Node.ELEMENT_NODE) continue;
      if (SKIP.has(String(n.localName).toLowerCase())) continue;
      if (isIconGlyph(n)) continue;
      if (n.tagName === 'INPUT' || n.tagName === 'SELECT' || n.tagName === 'TEXTAREA') {
        const u = unitFor(n);
        u.parts.push(controlText(n));
        if (labels) u.label = labelOf(n);
        continue; // a textarea's children are its default value, a select's are options
      }
      if (labels) {
        const l = labelOf(n);
        if (l) unitFor(n).label = l;
      }
      if (n.shadowRoot) walk(n.shadowRoot);
      walk(n);
    }
  };
  if (document.body) walk(document.body);

  // seen(u, box) — what is drawn at the centre of the box (or of one of the
  // unit's texts) is the unit itself: its text, or the element it labels.
  const clipBox = (r) => [Math.max(0, r.left), Math.max(0, r.top), Math.min(vw, r.right), Math.min(vh, r.bottom)];
  const hasArea = (b) => b[2] > b[0] && b[3] > b[1];
  const seen = (u, box, rects) => {
    const root = u.el.getRootNode();
    const finder = root.elementFromPoint ? root : document;
    const points = [box, ...rects.slice(0, 8)].map((b) => [(b[0] + b[2]) / 2, (b[1] + b[3]) / 2]);
    for (const [x, y] of points) {
      const hit = finder.elementFromPoint(x, y);
      if (!hit) continue;
      if (u.texts.length && !isInteractive(u.el) ? u.texts.some((t) => hit.contains(t)) : u.el === hit || u.el.contains(hit) || hit.contains(u.el)) return true;
    }
    return false;
  };
  const out = [];
  for (const u of units) {
    const el = u.el;
    const text = u.parts.join(' ');
    if (!text.trim() && !u.label.trim()) continue;
    if (el.checkVisibility && !el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
    // A control or an interactive element is as big as itself; a run of text
    // as big as the text.
    let r = el.getBoundingClientRect();
    let rects = [];
    if (u.texts.length && !isInteractive(el)) {
      rects = u.texts
        .map((t) => {
          const range = document.createRange();
          range.selectNodeContents(t);
          return range.getBoundingClientRect();
        })
        .filter((x) => x.width > 0 && x.height > 0);
      if (!rects.length) continue;
      r = {
        left: Math.min(...rects.map((x) => x.left)),
        top: Math.min(...rects.map((x) => x.top)),
        right: Math.max(...rects.map((x) => x.right)),
        bottom: Math.max(...rects.map((x) => x.bottom)),
      };
    }
    const box = clipBox(r);
    if (!hasArea(box)) continue;
    if (!seen(u, box, rects.map(clipBox).filter(hasArea))) continue;
    let clickable = !!el.closest(INTERACTIVE);
    if (!clickable) clickable = getComputedStyle(el).cursor === 'pointer';
    out.push({ text, label: u.label, box: [r.left, r.top, r.right, r.bottom], clickable });
  }
  return out;
}

// pickerAt({ x, y }) — the native picker a tap at this CSS point would open,
// as { type, el }: type "select" (a drop-down list), a date-like input type
// or "color", el the field. null for anything else. A file input is not a
// picker here: the tap goes through and the browser's file chooser is caught
// by the driver's filechooser listener.
export function pickerAt({ x, y }) {
  let el = document.elementFromPoint(x, y);
  while (el && el.shadowRoot) {
    const inner = el.shadowRoot.elementFromPoint(x, y);
    if (!inner || inner === el) break;
    el = inner;
  }
  if (!el) return null;
  const label = el.closest('label');
  if (label && label.control) el = label.control;
  const c = el.closest('select, input');
  if (!c || c.disabled) return null;
  if (c.tagName === 'SELECT') return c.multiple || c.size > 1 ? null : { type: 'select', el: c };
  const t = (c.type || '').toLowerCase();
  return ['date', 'time', 'datetime-local', 'month', 'week', 'color'].includes(t) ? { type: t, el: c } : null;
}

// focusedValue() — what the focused field holds (null when no field has
// focus): to tell whether a paste changed anything.
export function focusedValue() {
  let el = document.activeElement;
  while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
  if (!el) return null;
  if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') return el.value;
  if (el.isContentEditable) return el.textContent;
  return null;
}

// pickerExample({ type, now }) — a value for a date-like input type in the
// format the input itself takes, from the browser's local clock (now: a
// timestamp in ms, for tests; the clock when absent): date YYYY-MM-DD, time
// HH:MM, datetime-local YYYY-MM-DDTHH:MM, month YYYY-MM, week YYYY-Www,
// color a fixed #336699. null for any other type. It runs in the page, so it
// stands alone.
export function pickerExample({ type, now }) {
  const d = now === undefined || now === null ? new Date() : new Date(now);
  const p = (n) => String(n).padStart(2, '0');
  const month = `${d.getFullYear()}-${p(d.getMonth() + 1)}`;
  const date = `${month}-${p(d.getDate())}`;
  const time = `${p(d.getHours())}:${p(d.getMinutes())}`;
  if (type === 'date') return date;
  if (type === 'time') return time;
  if (type === 'datetime-local') return `${date}T${time}`;
  if (type === 'month') return month;
  if (type === 'week') {
    // ISO 8601: the week belongs to the year of its Thursday.
    const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
    t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
    const jan1 = Date.UTC(t.getUTCFullYear(), 0, 1);
    return `${t.getUTCFullYear()}-W${p(Math.ceil(((t.getTime() - jan1) / 86400000 + 1) / 7))}`;
  }
  if (type === 'color') return '#336699';
  return null;
}
