// The web driver's Node process: one Chromium through Playwright for a whole
// persona-lab session, driven by engine/lib/driver-web.sh.
//
//   node driver.mjs --socket <path> --parent <pid> --app-url <url>
//     [--allowed-origins "<origin> …"] [--viewport phone|desktop]
//     [--shot-width N] [--type-delay ms] [--headed]
//     [--files-dir <dir>] [--downloads-dir <dir>]
//
// --files-dir holds the files a file chooser offers, by name (gallery_add);
// --downloads-dir is where every finished download is saved. Both default to
// a directory next to the socket.
//
// It answers HTTP on the Unix socket: each request is one JSON object
// {"cmd": …}, each reply {"ok":true,…} or {"ok":false,"error":"…"} (HTTP 400
// only for a body that is not JSON or an unknown command). Commands run one at
// a time, in order. A reply never carries a URL; blocked navigations and
// errors go to stderr, which the shell sends to the driver's log.
//
// It stops on quit, on SIGTERM, SIGINT or SIGHUP, and when the --parent
// process is gone (a session killed with -9): the video is finished, the
// browser closed and the socket, the pid file and their directory removed.

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { createRequire } from 'node:module';
import { parseArgs } from 'node:util';
import {
  normalizeText,
  formatHints,
  formatNodesTsv,
  shotToCss,
  profileViewport,
  navAllowed,
  pickOption,
  pickFile,
  safeFileName,
  uniqueName,
  formatBytes,
  pngSize,
} from './lib/format.mjs';
import { collectUnits, pickerAt, focusedValue, pickerExample } from './lib/collect.mjs';

// Local time, like the engine's own log lines.
const log = (msg) => process.stderr.write(`[web-driver ${new Date().toTimeString().slice(0, 8)}] ${msg}\n`);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// --- arguments ------------------------------------------------------------------

const { values: A } = parseArgs({
  options: {
    socket: { type: 'string' },
    parent: { type: 'string' },
    'app-url': { type: 'string' },
    'allowed-origins': { type: 'string', default: '' },
    viewport: { type: 'string', default: 'phone' },
    'shot-width': { type: 'string', default: '540' },
    'type-delay': { type: 'string', default: '60' },
    // For the tests only: a fixed time limit for a typing action.
    'type-timeout-ms': { type: 'string' },
    headed: { type: 'boolean', default: false },
    'files-dir': { type: 'string' },
    'downloads-dir': { type: 'string' },
  },
  strict: true,
});
const SOCKET = A.socket;
const PARENT = Number(A.parent);
const APP_URL = A['app-url'];
const ALLOWED = A['allowed-origins'].split(/[\s,]+/).filter(Boolean);
const DESKTOP = A.viewport === 'desktop';
const SHOT_WIDTH = Number(A['shot-width']);
const TYPE_DELAY = Number(A['type-delay']) >= 0 ? Number(A['type-delay']) : 60;
const TYPE_TIMEOUT_MS = A['type-timeout-ms'] !== undefined ? Number(A['type-timeout-ms']) : null;
if (!SOCKET || !PARENT || !APP_URL || !(SHOT_WIDTH > 0) || !['phone', 'desktop'].includes(A.viewport)) {
  log('usage: driver.mjs --socket <path> --parent <pid> --app-url <url> [--viewport phone|desktop] [--shot-width N] [--type-delay ms] [--headed] [--files-dir <dir>] [--downloads-dir <dir>]');
  process.exit(2);
}
const DIR = path.dirname(SOCKET);
const FILES_DIR = A['files-dir'] ?? path.join(DIR, 'files');
const DOWNLOADS_DIR = A['downloads-dir'] ?? path.join(DIR, 'downloads');
const allowed = (url) => navAllowed(url, APP_URL, ALLOWED);
for (const o of ALLOWED) {
  if (!/^https?:\/\/[^/]/i.test(o)) log(`WARNING: --allowed-origins entry "${o}" is not an http(s) origin (scheme://host[:port]) and allows nothing`);
}

// --- the browser ------------------------------------------------------------------

let pw;
try {
  pw = await import('playwright');
} catch (e) {
  log(`Playwright is not installed for the web driver (${e.message.split('\n')[0]}) — run: cd engine/web && npm ci && npx playwright install chromium`);
  process.exit(1);
}
const PLAYWRIGHT_VERSION = createRequire(import.meta.url)('playwright/package.json').version;
const DEVICE_NAME = DESKTOP ? 'Desktop Chrome' : 'Pixel 7';
const { defaultBrowserType: _browserType, ...BASE } = pw.devices[DEVICE_NAME];

let browser;
try {
  // The signals are this process's to handle (shutdown, below): Playwright's
  // own handlers would close the browser before the video is finished.
  browser = await pw.chromium.launch({ headless: !A.headed, handleSIGINT: false, handleSIGTERM: false, handleSIGHUP: false });
} catch (e) {
  // "Executable doesn't exist …" comes with the install command in it.
  log(`could not start Chromium: ${e.message}`);
  process.exit(1);
}

// --- state ------------------------------------------------------------------------

const S = {
  settings: { fontScale: 1, dark: false, locale: undefined },
  ctx: null,
  ctxKey: '',
  page: null, // the active page: the persona's actions go here
  stack: [], // the open pages in the order they opened; [0] is the one start opened
  own: new WeakSet(), // pages this driver opened itself
  dialog: null, // { d, page, type, message, default, promptText }
  picker: null, // { el, type }
  chooser: null, // { fc, page, multiple, seq }: a file chooser the page opened
  chooserSeq: 0,
  downloads: [], // { name, bytes, size, seq }: saved, not told yet
  saving: new Set(), // { name, seq, epoch, done }: still downloading
  dlSeq: 0,
  dlEpoch: 0, // one per fresh context: a download of an older one is not kept
  clipboard: '',
  lastShot: null, // { path, w, h }
  video: null, // { page, path }
  blockedAt: 0,
  popups: [], // new tabs not decided yet
  blankSeen: new WeakSet(), // blank tabs given one more call to navigate
  creating: 0,
};
const dialogs = new EventEmitter();
const cdp = new WeakMap();
const lastAllowed = new WeakMap(); // page -> the last URL of the app's origins it showed

const settingsKey = (s) => JSON.stringify([s.fontScale, s.dark, s.locale ?? null]);

function contextOptions(s) {
  const pv = profileViewport(BASE, s.fontScale, SHOT_WIDTH);
  return {
    ...BASE,
    viewport: pv.viewport,
    screen: pv.screen,
    deviceScaleFactor: pv.deviceScaleFactor,
    colorScheme: s.dark ? 'dark' : 'light',
    ...(s.locale ? { locale: s.locale } : {}),
    permissions: ['clipboard-read', 'clipboard-write'],
    acceptDownloads: true,
  };
}

function firstLine(e) {
  return String((e && e.message) || e)
    .split('\n')[0]
    .replace(/\b[a-z][a-z0-9+.-]*:\/\/[^\s'")]+/gi, '<url>');
}

// route — a top-level navigation may reach APP_URL's origin and the allowed
// ones only. Everything else (subresources, iframes) goes through.
async function route(r, req) {
  try {
    if (req.isNavigationRequest()) {
      let top = true;
      try {
        top = req.frame().parentFrame() === null;
      } catch {
        top = true; // a new tab's first navigation: its frame does not exist yet
      }
      if (top && !allowed(req.url())) {
        log(`blocked a navigation to ${req.url()}`);
        S.blockedAt = Date.now();
        // "aborted" leaves the page where it was; other codes show an error page.
        return await r.abort('aborted');
      }
    }
    await r.continue();
  } catch {
    // the page or the context is gone
  }
}

// setupPage — every page, the driver's own and the ones the app opens. A
// filechooser listener also keeps the browser's own file dialog from opening:
// Playwright intercepts the chooser only while one is registered.
function setupPage(p) {
  p.on('dialog', (d) => onDialog(p, d));
  p.on('filechooser', (fc) => onChooser(p, fc));
  p.on('download', (dl) => onDownload(dl));
  p.on('framenavigated', (f) => {
    if (f !== p.mainFrame()) return;
    // A new document takes the chooser's field with it; a same-document
    // navigation (history.pushState, a router step) leaves it open. Only a
    // field whose handle no longer answers is let go. Not isConnected: an
    // input the page made and clicked without adding it is a live chooser.
    if (S.chooser && S.chooser.page === p) {
      const c = S.chooser;
      c.fc
        .element()
        .evaluate(() => 0)
        .catch(() => {
          if (S.chooser === c) S.chooser = null;
        });
    }
    if (f.url() !== 'about:blank' && allowed(f.url())) lastAllowed.set(p, f.url());
  });
  p.on('close', () => {
    S.stack = S.stack.filter((x) => x !== p);
    if (S.page === p) S.page = S.stack[S.stack.length - 1] ?? null;
    if (S.dialog && S.dialog.page === p) S.dialog = null;
    if (S.chooser && S.chooser.page === p) S.chooser = null;
    if (S.video && S.video.page === p) S.video = null;
  });
}

// onDialog — a message box stays open until the persona answers it;
// beforeunload is accepted at once.
function onDialog(p, d) {
  if (d.type() === 'beforeunload') {
    d.accept().catch(() => {});
    return;
  }
  if (p !== S.page || S.dialog) {
    log(`dismissed a ${d.type()} box that was not on the active page`);
    d.dismiss().catch(() => {});
    return;
  }
  S.dialog = { d, page: p, type: d.type(), message: d.message(), default: d.defaultValue(), promptText: null };
  dialogs.emit('open');
}

// onChooser — a file chooser stays open until the persona picks a file or
// leaves it. One that is not on the active page is dropped: intercepted, it
// shows nothing, and the field simply gets no file.
function onChooser(p, fc) {
  if (p !== S.page || S.dialog) {
    log('ignored a file chooser that was not on the active page');
    return;
  }
  S.chooser = { fc, page: p, multiple: fc.isMultiple(), seq: ++S.chooserSeq };
}

// listFiles — the names a file chooser offers: the regular files in
// FILES_DIR, no hidden ones, in plain code-unit order.
function listFiles() {
  try {
    return fs
      .readdirSync(FILES_DIR, { withFileTypes: true })
      .filter((e) => e.isFile() && !e.name.startsWith('.'))
      .map((e) => e.name)
      .sort();
  } catch {
    return [];
  }
}

// dropChooser — the persona left the chooser without a file. Chromium fires
// "cancel" on the field when its dialog is dismissed, and an app may reset
// its upload area on it, so the same event is sent.
async function dropChooser() {
  const c = S.chooser;
  S.chooser = null;
  if (c) await c.fc.element().evaluate((e) => e.dispatchEvent(new Event('cancel', { bubbles: true }))).catch(() => {});
}

// onDownload — every download is saved into DOWNLOADS_DIR under a name of
// its own (the suggested one, made safe and not taken); once it has finished
// it waits in S.downloads to be told. A download that finishes after a fresh
// context (another run) is removed instead.
function onDownload(dl) {
  let name;
  try {
    fs.mkdirSync(DOWNLOADS_DIR, { recursive: true, mode: 0o700 });
    const taken = [...fs.readdirSync(DOWNLOADS_DIR), ...[...S.saving].map((x) => x.name)];
    name = uniqueName(safeFileName(dl.suggestedFilename()), taken);
  } catch (e) {
    log(`a download could not be saved: ${firstLine(e)}`);
    dl.cancel().catch(() => {});
    return;
  }
  const file = path.join(DOWNLOADS_DIR, name);
  const entry = { name, seq: ++S.dlSeq, epoch: S.dlEpoch, done: null };
  S.saving.add(entry);
  entry.done = dl
    .saveAs(file)
    .then(() => {
      if (entry.epoch !== S.dlEpoch) {
        fs.rmSync(file, { force: true });
        return;
      }
      const bytes = fs.statSync(file).size;
      S.downloads.push({ name, bytes, size: formatBytes(bytes), seq: entry.seq });
    })
    .catch((e) => log(`a download failed: ${firstLine(e)}`))
    .finally(() => S.saving.delete(entry));
}

async function openContext(storageState) {
  const ctx = await browser.newContext({ ...contextOptions(S.settings), ...(storageState ? { storageState } : {}) });
  await ctx.route('**/*', route);
  ctx.on('page', (p) => {
    if (S.creating || S.own.has(p)) return;
    setupPage(p);
    S.popups.push(p);
  });
  S.ctx = ctx;
  S.ctxKey = settingsKey(S.settings);
}

async function closeContext() {
  await stopVideo();
  const ctx = S.ctx;
  S.ctx = null;
  S.page = null;
  S.stack = [];
  S.dialog = null;
  S.picker = null;
  S.chooser = null;
  if (ctx) await ctx.close().catch(() => {});
}

async function ensureContext() {
  if (!S.ctx) await openContext();
}

async function newPage() {
  S.creating++;
  try {
    const p = await S.ctx.newPage();
    S.own.add(p);
    setupPage(p);
    return p;
  } finally {
    S.creating--;
  }
}

// recreateContext — the settings changed: a new context with them, the
// storage (cookies, localStorage, IndexedDB) carried across, and the page
// that was open reopened where it was.
async function recreateContext() {
  const state = await S.ctx.storageState({ indexedDB: true }).catch((e) => {
    log(`the storage could not be carried across: ${firstLine(e)}`);
    return undefined;
  });
  const first = S.stack[0];
  const url = first && !first.isClosed() ? first.url() : null;
  if (S.video) log('WARNING: a profile or locale change ends the recording (the page it recorded is closed)');
  await closeContext();
  await openContext(state);
  if (url && url !== 'about:blank' && allowed(url)) {
    const p = await newPage();
    S.stack = [p];
    S.page = p;
    await p.goto(url, { waitUntil: 'load', timeout: 45000 }).catch((e) => log(`reopening the page: ${firstLine(e)}`));
  }
}

function needPage() {
  if (!S.page || S.page.isClosed()) throw new Error('no page is open (app_start first)');
  return S.page;
}

// hookPrep — a hook finds the screen as the persona left it. An open message
// box would make every page call hang, so it is dismissed first. A read
// (eval, nodes) leaves an open picker or file chooser alone; anything that
// acts forgets them (no cancel event: a hook is not the persona).
async function hookPrep({ read = false } = {}) {
  if (S.dialog) {
    log(`a ${S.dialog.type} box was open when a hook needed the page — dismissed`);
    const d = S.dialog.d;
    S.dialog = null;
    await d.dismiss().catch(() => {});
  }
  if (!read) {
    S.picker = null;
    S.chooser = null;
  }
}

// raceDialog(promise) — {} when it settles, {dialog: true} as soon as a message
// box opens: an action that opens one does not finish until it is answered.
function raceDialog(p) {
  return new Promise((resolve, reject) => {
    const onOpen = () => {
      dialogs.off('open', onOpen);
      p.catch(() => {});
      resolve({ dialog: true });
    };
    dialogs.on('open', onOpen);
    p.then(
      () => {
        dialogs.off('open', onOpen);
        resolve({});
      },
      (e) => {
        dialogs.off('open', onOpen);
        reject(e);
      },
    );
  });
}

const dialogInfo = () =>
  S.dialog ? { type: S.dialog.type, message: S.dialog.message, default: S.dialog.promptText ?? S.dialog.default } : null;

// --- input ------------------------------------------------------------------------

// toCss — a screenshot point in the page's CSS px, with the page's size now.
function toCss(page, x, y) {
  const vp = page.viewportSize();
  const pngW = S.lastShot ? S.lastShot.w : SHOT_WIDTH;
  return shotToCss(Number(x), Number(y), { ratio: vp.width / pngW, width: vp.width, height: vp.height });
}

async function cdpFor(page) {
  let c = cdp.get(page);
  if (!c) {
    c = await page.context().newCDPSession(page);
    cdp.set(page, c);
  }
  return c;
}

async function touch(page, type, points) {
  const c = await cdpFor(page);
  await c.send('Input.dispatchTouchEvent', { type, touchPoints: points.map((p) => ({ x: p.x, y: p.y })) });
}

// mouseRaw — a mouse event sent straight to the browser. A drag made with
// page.mouse goes through Playwright's drag interception, which never
// returns when the drag starts over a sandboxed iframe (a framed preview):
// the action timed out and every mouse action after it hung.
async function mouseRaw(page, type, p, pressed) {
  const c = await cdpFor(page);
  await c.send('Input.dispatchMouseEvent', {
    type,
    x: p.x,
    y: p.y,
    button: pressed || type !== 'mouseMoved' ? 'left' : 'none',
    buttons: pressed ? 1 : 0,
    clickCount: type === 'mouseMoved' ? 0 : 1,
  });
}

async function tapAt(page, c) {
  if (DESKTOP) await page.mouse.click(c.x, c.y);
  else await page.touchscreen.tap(c.x, c.y);
}

async function pressAt(page, c) {
  if (DESKTOP) {
    await page.mouse.move(c.x, c.y);
    await page.mouse.down();
    await sleep(900);
    await page.mouse.up();
  } else {
    await touch(page, 'touchStart', [c]);
    await sleep(900);
    await touch(page, 'touchEnd', []);
  }
}

async function dragFrom(page, a, b, ms) {
  const n = 12;
  const at = (i) => ({ x: a.x + ((b.x - a.x) * i) / n, y: a.y + ((b.y - a.y) * i) / n });
  if (DESKTOP) {
    await mouseRaw(page, 'mouseMoved', a, false);
    await mouseRaw(page, 'mousePressed', a, true);
    for (let i = 1; i <= n; i++) {
      await mouseRaw(page, 'mouseMoved', at(i), true);
      await sleep(ms / n);
    }
    await mouseRaw(page, 'mouseReleased', b, false);
    return;
  }
  await touch(page, 'touchStart', [a]);
  for (let i = 1; i <= n; i++) {
    await touch(page, 'touchMove', [at(i)]);
    await sleep(ms / n);
  }
  await touch(page, 'touchEnd', []);
}

// scroll — as on Android: a drag from 70% to 30% of the height (down) or back;
// on desktop the mouse wheel by as much, at the centre.
async function scroll(page, direction, at = null) {
  const vp = page.viewportSize();
  const span = vp.height * 0.4;
  if (DESKTOP) {
    // The wheel scrolls what is under the pointer: the page at the centre,
    // or a framed area (a preview, a panel) when the persona names a point.
    await page.mouse.move(at ? at.x : vp.width / 2, at ? at.y : vp.height / 2);
    await page.mouse.wheel(0, (direction === 'up' ? -1 : 1) * span);
    await sleep(300);
    return;
  }
  // A touch drag over 40 % of the height: from 70 % to 30 % (down) or back.
  // With a point the finger goes down on it, as a person puts it on the panel
  // they mean (a drag that starts outside the panel scrolls the page), and
  // moves as far as the screen allows.
  if (at) {
    const end = direction === 'up' ? Math.min(at.y + span, vp.height - 8) : Math.max(at.y - span, 8);
    await dragFrom(page, at, { x: at.x, y: end }, 500);
    return;
  }
  const top = { x: vp.width / 2, y: vp.height * 0.3 };
  const bottom = { x: vp.width / 2, y: vp.height * 0.7 };
  if (direction === 'up') await dragFrom(page, top, bottom, 500);
  else await dragFrom(page, bottom, top, 500);
}

// --- native pickers ---------------------------------------------------------------
//
// A select's list and a date input's calendar are drawn by the browser outside
// the page, so a screenshot never shows them. A tap on such a field focuses it
// instead and keeps it as the open picker: screen_notes says what is in it, and
// the persona's next "type" chooses or fills.

// exampleFor — a value the picker's type takes, from the page's own clock, so
// the persona is shown today and not a date that has gone by.
async function exampleFor(type) {
  const page = S.page;
  if (!page || page.isClosed()) return undefined;
  return (await page.evaluate(pickerExample, { type }).catch(() => null)) ?? undefined;
}

async function closePicker() {
  const pk = S.picker;
  S.picker = null;
  if (pk && pk.el) await pk.el.evaluate((e) => e.blur()).catch(() => {});
}

function pickerOptions(el) {
  return el.evaluate((s) =>
    [...s.options].map((o, index) => ({
      index,
      label: (o.label || o.textContent || '').trim(),
      value: o.value,
      selected: o.selected,
      disabled: o.disabled,
    })),
  );
}

// pickerType — the persona's text into the open picker.
async function pickerType(text) {
  const pk = S.picker;
  if (pk.type === 'select') {
    const options = (await pickerOptions(pk.el)).filter((o) => !o.disabled);
    const o = pickOption(options, text);
    if (!o) return { options: options.map((x) => x.label) };
    await pk.el.selectOption({ index: o.index });
    await closePicker();
    return { selected: o.label };
  }
  const typed = String(text ?? '').trim();
  try {
    const before = await pk.el.inputValue().catch(() => '');
    await pk.el.fill(typed, { timeout: 5000 });
    // fill() does not throw on text a date-like input cannot hold: it leaves
    // the field empty (or as it was). Read it back.
    const after = await pk.el.inputValue().catch(() => typed);
    // The same value written another way is accepted: a colour in another
    // case, a time with a ":00" seconds part.
    const norm = (v) => String(v).toLowerCase().replace(/:00$/, '');
    if (typed !== '' && (after === '' || (after === before && norm(typed) !== norm(after)))) {
      if (before !== '') await pk.el.fill(before, { timeout: 5000 }).catch(() => {});
      throw new Error(`the field kept "${after}"`);
    }
  } catch (e) {
    log(`a ${pk.type} field did not take the text: ${firstLine(e)}`);
    return { filled: false, example: await exampleFor(pk.type) };
  }
  await closePicker();
  return { filled: true };
}

// chooserType — the persona's text names a file for the open chooser. No
// match leaves it open and says which files there are; a reply names the
// file only, never where it lies.
async function chooserType(text) {
  const names = listFiles();
  const name = pickFile(names, text);
  if (!name) return { files: names };
  const fc = S.chooser.fc;
  S.chooser = null;
  S.blockedAt = 0;
  let r;
  try {
    r = await raceDialog(fc.setFiles(path.join(FILES_DIR, name)));
  } catch (e) {
    log(`the file chooser did not take the file: ${firstLine(e)}`);
    return { chooser: 'gone' };
  }
  if (r.dialog) return { picked: name, dialog: dialogInfo(), ...(await popupFacts()) };
  await sleep(300); // the page's change handler, and a tab it opens
  return { picked: name, ...(await popupFacts()) };
}

// --- the persona's actions --------------------------------------------------------

async function dialogAct(q) {
  const D = S.dialog;
  if (q.type === 'enter') {
    S.dialog = null;
    await D.d.accept(D.type === 'prompt' ? (D.promptText ?? D.default) : undefined).catch(() => {});
    await sleep(100);
    return { answered: 'accepted' };
  }
  if (q.type === 'back') {
    S.dialog = null;
    await D.d.dismiss().catch(() => {});
    await sleep(100);
    return { answered: 'dismissed' };
  }
  if (q.type === 'type' && D.type === 'prompt') {
    D.promptText = String(q.text ?? '');
    return { prompt_text: true };
  }
  return { refused: 'dialog' };
}

// back — the page's history first; at its start a tab the app opened is
// closed and the one under it comes back; otherwise there is nowhere to go.
async function back(page) {
  const can = await page.evaluate(() => (window.navigation ? navigation.canGoBack : history.length > 1)).catch(() => false);
  if (can) {
    const r = await raceDialog(page.goBack({ waitUntil: 'commit', timeout: 15000 }));
    return r.dialog ? { dialog: dialogInfo() } : {};
  }
  if (S.stack.length > 1 && page !== S.stack[0]) {
    await page.close().catch(() => {});
    S.page = S.stack[S.stack.length - 1] ?? null;
    return { popup: 'closed' };
  }
  return { history: false };
}

// paste — Ctrl/Cmd+V into the focused field; when the field did not change
// (a page that ignores the key), the text goes in as typed input.
async function paste(page) {
  const before = await page.evaluate(focusedValue).catch(() => null);
  if (before === null) return { pasted: false, no_field: true };
  let text = await page.evaluate(() => navigator.clipboard.readText()).catch(() => '');
  if (!text && S.clipboard) {
    text = S.clipboard;
    await page.evaluate((t) => navigator.clipboard.writeText(t), text).catch(() => {});
  }
  if (!text) return { pasted: false };
  const r = await raceDialog(page.keyboard.press('ControlOrMeta+V'));
  if (r.dialog) return r;
  const after = await page.evaluate(focusedValue).catch(() => null);
  if (after === before) await page.keyboard.insertText(text);
  return {};
}

// popupFacts — what the action opened: a tab that is now the active page, or
// a tab or a navigation refused because it leaves the app. Tabs still waiting
// from earlier are decided here too. A blank tab is closed at once only when
// a navigation was just refused (its own); otherwise it may be a page that
// opens about:blank and sets the tab's location a moment later (payment,
// PDF, sign-in), so it waits for the next call: adopted once it shows the
// app, closed if it is still blank then or has gone outside the app.
async function popupFacts() {
  const pending = S.popups.filter((p) => !p.isClosed());
  S.popups = [];
  let blocked = S.blockedAt > 0;
  let opened = null;
  for (const p of pending) {
    await p.waitForLoadState('domcontentloaded', { timeout: 3000 }).catch(() => {});
    const url = p.url();
    // A tab whose only navigation became a download (a PDF link with
    // target=_blank) has no URL at all: it is a blank tab, not a foreign one.
    if (url === 'about:blank' || url === '') {
      if (S.blockedAt > 0 || S.blankSeen.has(p)) {
        log('closed a new tab that stayed blank (its navigation was refused, or it had none)');
        await p.close().catch(() => {});
      } else {
        S.blankSeen.add(p);
        S.popups.push(p);
      }
    } else if (allowed(url)) {
      opened = p;
    } else {
      log(`closed a new tab that went outside the app's origins (${url})`);
      await p.close().catch(() => {});
      blocked = true;
    }
  }
  if (opened) {
    S.stack.push(opened);
    S.page = opened;
    return { popup: 'opened', ...(blocked ? { blocked: true } : {}) };
  }
  return blocked ? { blocked: true } : {};
}

// guardOrigin — the route handler sees only the first URL of a redirect
// chain (and nothing a service worker answers), so a same-origin link can
// still land on another site. When the active page is outside the app's
// origins it goes back to where it was (a tab with nowhere to go is closed).
// True when that happened. Chromium's error page is left alone: it is the
// app's own server failing, and it carries no foreign content.
async function guardOrigin() {
  const page = S.page;
  if (!page || page.isClosed()) return false;
  const url = page.url();
  if (url === 'about:blank' || url.startsWith('chrome-error://') || allowed(url)) return false;
  log(`the page left the app's origins (${url}) — taking it back`);
  await page.goBack({ waitUntil: 'load', timeout: 15000 }).catch(() => null);
  if (page.isClosed() || allowed(page.url())) return true;
  if (page !== S.stack[0]) {
    await page.close().catch(() => {});
    return true;
  }
  const back = lastAllowed.get(page) || APP_URL;
  await page.goto(back, { waitUntil: 'load', timeout: 30000 }).catch((e) => log(`going back to the app: ${firstLine(e)}`));
  if (!allowed(page.url())) await page.goto('about:blank').catch(() => {});
  return true;
}

// typeText — one character at a time, so a typing that has to stop (its
// time is up, or a message box opened) stops at the next character. A "\b"
// is the Backspace key, as on a keyboard (a persona erasing that way once
// wrote the raw control characters into a title); other control characters
// but line breaks and tabs are no keys at all and are skipped.
async function typeText(page, text, signal, progress = { n: 0 }) {
  for (const ch of String(text)) {
    if (signal.aborted) throw new Error('typing stopped');
    progress.n++; // counted before the key: a box the key opens holds the call
    if (ch === '\b') await page.keyboard.press('Backspace');
    else if (/\p{Cc}/u.test(ch) && ch !== '\n' && ch !== '\t') continue;
    else await page.keyboard.type(ch);
    if (TYPE_DELAY > 0) await sleep(TYPE_DELAY);
  }
}

// erase — Backspace n times in the focused field; nothing without one.
async function erase(page, n) {
  if ((await page.evaluate(focusedValue).catch(() => null)) === null) return { deleted: 0, no_field: true };
  for (let i = 0; i < n; i++) {
    await page.keyboard.press('Backspace');
    if (TYPE_DELAY > 0) await sleep(Math.min(TYPE_DELAY, 20));
  }
  return {};
}

// act — the action, then what it opened in the browser: a file chooser, and
// the downloads it started (waited for up to 2 s; a slower one is told by the
// next notes). A download named here is told again by notes, as a browser's
// own download notice would stay.
async function act(q, signal) {
  const c0 = S.chooserSeq;
  const d0 = S.dlSeq;
  const facts = await actOn(q, signal);
  if (await guardOrigin()) facts.blocked = true;
  if (S.chooser && S.chooser.seq > c0) facts.chooser = 'opened';
  const started = [...S.saving].filter((x) => x.seq > d0);
  if (started.length) await Promise.race([Promise.allSettled(started.map((x) => x.done)), sleep(2000)]);
  const got = S.downloads.filter((x) => x.seq > d0).map((x) => x.name);
  if (got.length) facts.downloaded = got;
  return facts;
}

// dropStaleChooser — a chooser whose page has closed or is no longer the
// active one cannot take a file any more.
function dropStaleChooser() {
  if (S.chooser && (S.chooser.page.isClosed() || S.chooser.page !== S.page)) S.chooser = null;
}

async function actOn(q, signal) {
  const page = needPage();
  if (S.dialog) return dialogAct(q);
  dropStaleChooser();
  if (S.chooser) {
    if (q.type === 'type') return chooserType(q.text);
    await dropChooser();
    if (q.type === 'back') return { closed: 'chooser' };
  }
  if (S.picker) {
    if (q.type === 'type') {
      return pickerType(q.text);
    } else if (q.type === 'back') {
      await closePicker();
      return { closed: 'picker' };
    } else {
      await closePicker();
    }
  }
  S.blockedAt = 0;
  let r = {};
  let settle = false;
  switch (q.type) {
    case 'tap': {
      const c = toCss(page, q.x, q.y);
      const h = await page.evaluateHandle(pickerAt, c).catch(() => null);
      const type = h ? await h.evaluate((o) => (o ? o.type : null)).catch(() => null) : null;
      if (type) {
        const el = (await h.getProperty('el')).asElement();
        // Focus opens no native popup; no key is pressed (an Escape would
        // close a modal dialog the field sits in).
        await el.evaluate((e) => e.focus()).catch(() => {});
        S.picker = { el, type };
        return { picker: type };
      }
      r = await raceDialog(tapAt(page, c));
      settle = true;
      break;
    }
    case 'long_press':
      r = await raceDialog(pressAt(page, toCss(page, q.x, q.y)));
      settle = true;
      break;
    case 'swipe':
      r = await raceDialog(dragFrom(page, toCss(page, q.x1, q.y1), toCss(page, q.x2, q.y2), 400));
      break;
    case 'scroll':
      r = await raceDialog(scroll(page, q.direction === 'up' ? 'up' : 'down', q.x != null && q.y != null ? toCss(page, q.x, q.y) : null));
      break;
    case 'type': {
      const stop = new AbortController();
      if (signal) signal.addEventListener('abort', () => stop.abort());
      const progress = { n: 0 };
      const text = String(q.text ?? '');
      r = await raceDialog(typeText(page, text, stop.signal, progress));
      if (r.dialog) {
        stop.abort(); // the rest of the text must not land on the page after the box
        if (progress.n < [...text].length) return { dialog: dialogInfo(), typed: progress.n, ...(await popupFacts()) };
      }
      settle = true;
      break;
    }
    case 'enter':
      r = await raceDialog(page.keyboard.press('Enter'));
      settle = true;
      break;
    case 'back':
      return back(page);
    case 'paste':
      r = await paste(page);
      if (r.pasted === false) return r;
      settle = true;
      break;
    case 'delete': {
      const n = Math.min(Math.max(Number.parseInt(q.count, 10) || 1, 1), 200);
      const before = await page.evaluate(focusedValue).catch(() => null);
      if (before === null) return { deleted: 0, no_field: true };
      r = await raceDialog(erase(page, n));
      settle = true;
      break;
    }
    default:
      throw new Error(`unknown action type: ${q.type}`);
  }
  if (r.dialog) return { dialog: dialogInfo(), ...(await popupFacts()) };
  if (settle) await sleep(300); // a tab the action opens arrives a moment later
  return popupFacts();
}

// --- perception -------------------------------------------------------------------

async function shot(q) {
  if (!S.dialog && S.popups.length) {
    const f = await popupFacts();
    if (f.popup) log('a tab that opened late is now the active page');
  }
  if (!S.dialog && (await guardOrigin())) log('a late redirect out of the app was taken back before the screenshot');
  const page = needPage();
  if (!S.dialog) await page.waitForLoadState('domcontentloaded', { timeout: 5000 }).catch(() => {});
  let buf;
  try {
    buf = await page.screenshot({ path: q.path, scale: 'device', caret: 'initial', timeout: S.dialog ? 3000 : 10000 });
  } catch (e) {
    // While a message box is open the page does not paint: the last
    // screenshot is the screen under it.
    if (S.dialog && S.lastShot && fs.existsSync(S.lastShot.path)) {
      fs.copyFileSync(S.lastShot.path, q.path);
      return { w: S.lastShot.w, h: S.lastShot.h, reused: true };
    }
    throw e;
  }
  const size = pngSize(buf);
  if (!size) throw new Error('the screenshot is not a PNG');
  S.lastShot = { path: q.path, w: size.width, h: size.height };
  return { w: size.width, h: size.height, reused: false };
}

async function units(page, labels) {
  if (!allowed(page.url())) return []; // an error page, or an origin the app does not own
  return page.evaluate(collectUnits, { labels });
}

async function hints(q) {
  const mode = q.mode === 'full' ? 'full' : q.mode === 'none' ? 'none' : 'text';
  if (S.dialog || mode === 'none' || !S.page || S.page.isClosed()) return { lines: [] };
  const page = S.page;
  const vp = page.viewportSize();
  const ratio = (S.lastShot ? S.lastShot.w : SHOT_WIDTH) / vp.width;
  const s = formatHints(await units(page, mode === 'full'), { mode, ratio, viewport: vp });
  return { lines: s ? s.split('\n') : [] };
}

// notes — what the browser shows outside the page: a message box, a picker
// or a file chooser, and the downloads that finished since the last call
// (told once here; they need nothing from the page, so a box does not hold
// them back).
async function notes() {
  let picker = null;
  dropStaleChooser();
  // With a message box open the page is blocked: nothing is evaluated in it.
  if (S.chooser && !S.dialog) {
    picker = { type: 'file', files: listFiles(), multiple: S.chooser.multiple };
  } else if (S.picker && !S.dialog) {
    picker = { type: S.picker.type };
    const example = await exampleFor(S.picker.type);
    if (example !== undefined) picker.example = example;
    if (S.picker.type === 'select') {
      const opts = await pickerOptions(S.picker.el).catch(() => []);
      picker.options = opts.filter((o) => !o.disabled).map((o) => ({ label: o.label, selected: o.selected }));
    }
  }
  const downloads = S.downloads.splice(0).map(({ name, bytes, size }) => ({ name, bytes, size }));
  return { dialog: dialogInfo(), picker, downloads };
}

async function nodes() {
  await hookPrep({ read: true });
  const page = needPage();
  const vp = page.viewportSize();
  const list = (await units(page, true))
    .map((u) => ({
      clickable: u.clickable,
      box: [Math.max(0, u.box[0]), Math.max(0, u.box[1]), Math.min(vp.width, u.box[2]), Math.min(vp.height, u.box[3])],
      text: normalizeText(u.text),
      label: normalizeText(u.label),
    }))
    .filter((n) => (n.text || n.label) && n.box[2] > n.box[0] && n.box[3] > n.box[1]);
  return { tsv: formatNodesTsv(list) };
}

// --- video ------------------------------------------------------------------------
//
// One file, of the page the persona started on: a tab the app opens is not in
// it (the video keeps showing the page under that tab).

async function videoStart(q) {
  const page = needPage();
  await stopVideo();
  // The frames come at the CSS viewport's size and are never scaled up, so a
  // bigger video would show the page in one corner on a grey field. The
  // video is the viewport (even sides, for the encoder); video_compact scales
  // the mp4 to the screenshot width.
  const vp = page.viewportSize();
  const even = (n) => Math.max(2, n - (n % 2));
  await page.screencast.start({ path: q.path, size: { width: even(vp.width), height: even(vp.height) } });
  S.video = { page, path: q.path };
  return {};
}

async function stopVideo() {
  const v = S.video;
  S.video = null;
  if (!v) return null;
  try {
    await v.page.screencast.stop();
  } catch (e) {
    log(`finishing the video: ${firstLine(e)}`);
  }
  return v.path;
}

// --- the commands -----------------------------------------------------------------

// measure — the default profile's CSS viewport and the size of a screenshot
// of it, from a throwaway context.
async function measure() {
  const ctx = await browser.newContext(contextOptions({ fontScale: 1, dark: false }));
  try {
    const p = await ctx.newPage();
    // A page laid out for the device, as an app's is (about:blank is not).
    await p.setContent('<meta name="viewport" content="width=device-width, initial-scale=1"><body></body>');
    const size = pngSize(await p.screenshot({ scale: 'device' }));
    const vp = p.viewportSize();
    return { css_w: vp.width, css_h: vp.height, shot_w: size.width, shot_h: size.height, name: DEVICE_NAME };
  } finally {
    await ctx.close().catch(() => {});
  }
}

async function probe() {
  try {
    await fetch(APP_URL, { redirect: 'manual', signal: AbortSignal.timeout(15000) });
    return {};
  } catch (e) {
    const c = e && e.cause;
    throw new Error(c && c.code ? c.code : firstLine(e));
  }
}

async function setSettings(next) {
  S.settings = { ...S.settings, ...next };
  if (S.ctx && settingsKey(S.settings) !== S.ctxKey) await recreateContext();
  return {};
}

async function start() {
  await hookPrep();
  await ensureContext();
  if (!S.page || S.page.isClosed()) {
    const p = await newPage();
    S.stack = [p];
    S.page = p;
  }
  await S.page.goto(APP_URL, { waitUntil: 'load', timeout: 45000 });
  if (await guardOrigin()) throw new Error("APP_URL redirected outside the app's origins (see WEB_ALLOWED_ORIGINS)");
  return {};
}

async function pagesClose() {
  await hookPrep();
  await stopVideo();
  const pages = S.ctx ? S.ctx.pages() : [];
  S.page = null;
  S.stack = [];
  for (const p of pages) await p.close().catch(() => {});
  return {};
}

// ready — the page has loaded and its body shows some text, within timeout_s.
async function ready(q) {
  const deadline = Date.now() + Math.max(1, Number(q.timeout_s) || 60) * 1000;
  while (Date.now() < deadline) {
    if (S.dialog) return { ready: true }; // the app is up, showing a message box
    const page = S.page;
    if (page && !page.isClosed() && page.url() !== 'about:blank' && allowed(page.url())) {
      await page.waitForLoadState('load', { timeout: Math.max(100, deadline - Date.now()) }).catch(() => {});
      let n = 0;
      const r = await raceDialog(
        page.evaluate(() => (document.body ? document.body.innerText.trim().length : 0)).then((v) => {
          n = v;
        }),
      ).catch(() => ({}));
      if (r.dialog || n > 0) return { ready: true };
    }
    await sleep(250);
  }
  return { ready: false };
}

async function evalExpr(q) {
  await hookPrep({ read: true });
  const v = await needPage().evaluate(String(q.expr ?? ''));
  return { value: v === undefined ? null : v };
}

async function gotoUrl(q) {
  await hookPrep();
  const page = needPage();
  const url = new URL(String(q.url ?? ''), APP_URL).href;
  if (!allowed(url)) {
    log(`goto refused: ${url} is neither APP_URL's origin nor an allowed one`);
    throw new Error("neither APP_URL's origin nor an allowed one");
  }
  await page.goto(url, { waitUntil: 'load', timeout: 45000 });
  if (await guardOrigin()) throw new Error("the page redirected outside the app's origins");
  return {};
}

// clearClipboard — forgets what a hook put on the clipboard. Chromium keeps
// one clipboard for the whole browser, not one per context, so the text would
// outlive the context it was set for: a short-lived blank page on the app's
// origin (answered here, nothing is fetched) empties it.
async function clearClipboard() {
  S.clipboard = '';
  let p = null;
  try {
    p = await newPage();
    await p.route('**/*', (r) => r.fulfill({ contentType: 'text/html', body: '<!doctype html><title>.</title>' }));
    await p.goto(new URL('/', APP_URL).href, { waitUntil: 'load', timeout: 15000 });
    await p.evaluate(() => navigator.clipboard.writeText(''));
  } catch (e) {
    log(`clipboard: could not be emptied: ${firstLine(e)}`);
  } finally {
    if (p) await p.close().catch(() => {});
  }
}

async function clipboard(q) {
  S.clipboard = String(q.text ?? '');
  const page = S.page;
  if (page && !page.isClosed() && allowed(page.url())) {
    await page.evaluate((t) => navigator.clipboard.writeText(t), S.clipboard).catch((e) => log(`clipboard: ${firstLine(e)}`));
  }
  return {};
}

const COMMANDS = {
  ping: async () => ({ playwright: PLAYWRIGHT_VERSION, browser: `Chromium ${browser.version()}` }),
  device: measure,
  probe,
  profile: (q) => setSettings({ fontScale: Number(q.font_scale) > 0 ? Number(q.font_scale) : 1, dark: q.dark === true }),
  locale: (q) => setSettings({ locale: q.locale ? String(q.locale) : undefined }),
  context_new: async () => {
    await closeContext();
    // A fresh context is a fresh install: the last run's downloads go too.
    S.dlEpoch++;
    S.downloads = [];
    S.saving.clear();
    if (path.dirname(DOWNLOADS_DIR) === DIR) fs.rmSync(DOWNLOADS_DIR, { recursive: true, force: true });
    await openContext();
    await clearClipboard(); // a fresh context is a fresh install: nothing copied yet
    return {};
  },
  pages_close: pagesClose,
  start,
  ready,
  shot,
  hints,
  notes,
  act,
  nodes,
  tap_css: async (q) => {
    await hookPrep();
    await tapAt(needPage(), { x: Number(q.x), y: Number(q.y) });
    return {};
  },
  scroll_css: async (q) => {
    await hookPrep();
    await scroll(needPage(), q.direction === 'up' ? 'up' : 'down');
    return {};
  },
  eval: evalExpr,
  goto: gotoUrl,
  clipboard,
  video_start: videoStart,
  video_stop: async () => ({ path: await stopVideo() }),
};

// timeoutFor — about 10 s less than the shell's curl --max-time, so a slow
// command ends in an error reply rather than a dropped connection.
const LONG = new Set(['device', 'probe', 'profile', 'locale', 'context_new', 'pages_close', 'start', 'goto']);
function timeoutFor(q) {
  if (q.cmd === 'ready') return (Math.max(1, Number(q.timeout_s) || 60) + 5) * 1000;
  // About 6 ms of overhead per character on top of the delay; 20 ms is
  // budgeted. The shell gives twice that plus 30 s, so it always waits longer.
  if (q.cmd === 'act' && q.type === 'type') return TYPE_TIMEOUT_MS ?? 15000 + [...String(q.text ?? '')].length * (TYPE_DELAY + 20);
  return LONG.has(q.cmd) ? 50000 : 20000;
}

// run(fn, q) — the command with its time limit. When the limit passes, the
// reply is an error and the command is told to stop (typing checks between
// characters); the queue moves on once it has stopped, or 2 s later.
function run(fn, q) {
  const ms = timeoutFor(q);
  const ac = new AbortController();
  const op = Promise.resolve().then(() => fn(q, ac.signal));
  let t;
  const late = new Promise((_, reject) => {
    t = setTimeout(() => {
      ac.abort();
      reject(new Error(`${q.cmd} took longer than ${ms / 1000}s`));
    }, ms);
  });
  const reply = Promise.race([op, late]).finally(() => clearTimeout(t));
  const done = Promise.race([op, late.catch(() => sleep(2000))]).catch(() => {});
  return { reply, done };
}

let chain = Promise.resolve();
function enqueue(fn, q) {
  const started = chain.then(() => run(fn, q));
  chain = started.then((x) => x.done);
  return started.then((x) => x.reply);
}

// --- the server and the way out ---------------------------------------------------

function send(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
  res.end(body);
}

const server = http.createServer((req, res) => {
  let body = '';
  req.setEncoding('utf8');
  req.on('data', (c) => (body += c));
  req.on('end', async () => {
    let q;
    try {
      q = JSON.parse(body);
    } catch {
      return send(res, 400, { ok: false, error: 'the request is not JSON' });
    }
    if (q && q.cmd === 'quit') {
      send(res, 200, { ok: true });
      return shutdown('quit');
    }
    const fn = q && Object.hasOwn(COMMANDS, q.cmd) ? COMMANDS[q.cmd] : null;
    if (!fn) return send(res, 400, { ok: false, error: `unknown command: ${q && q.cmd}` });
    try {
      const r = await enqueue(fn, q);
      send(res, 200, { ok: true, ...r });
    } catch (e) {
      log(`${q.cmd}: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
      send(res, 200, { ok: false, error: firstLine(e) });
    }
  });
});

// removeFiles — also the file chooser's files and the downloads, when they
// are in the driver's directory: a session killed with -9 never reaches
// device_release, which would remove them.
function removeFiles() {
  for (const f of [SOCKET, path.join(DIR, 'driver.pid')]) {
    try {
      fs.unlinkSync(f);
    } catch {}
  }
  for (const d of [FILES_DIR, DOWNLOADS_DIR]) {
    try {
      if (path.dirname(d) === DIR) fs.rmSync(d, { recursive: true, force: true });
    } catch {}
  }
  try {
    fs.rmdirSync(DIR);
  } catch {}
}

let down = false;
async function shutdown(reason) {
  if (down) return;
  down = true;
  log(`stopping: ${reason}`);
  setTimeout(() => {
    removeFiles();
    process.exit(0);
  }, 10000);
  await stopVideo().catch(() => {});
  server.close();
  await browser.close().catch(() => {});
  removeFiles();
  process.exit(0);
}

for (const sig of ['SIGTERM', 'SIGINT', 'SIGHUP']) process.on(sig, () => shutdown(sig));

// The session's shell may die without a word (kill -9): then so does this. The
// pid is the session's own, not this process's parent: a subshell may be that.
function parentAlive() {
  try {
    process.kill(PARENT, 0);
    return true;
  } catch (e) {
    return e.code === 'EPERM';
  }
}
setInterval(() => {
  if (!parentAlive()) shutdown(`the session shell (${PARENT}) is gone`);
}, 500);

try {
  fs.unlinkSync(SOCKET);
} catch {}
server.listen(SOCKET, () => log(`listening (Playwright ${PLAYWRIGHT_VERSION}, Chromium ${browser.version()}, ${DEVICE_NAME})`));
