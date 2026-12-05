// The web driver against a real Chromium: driver.mjs is started as the shell
// starts it, on the fixture pages served by serve.mjs, and called over its
// socket. Needs `npm ci && npx playwright install chromium` in engine/web.
//
//   node --test test/browser.test.mjs

import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { serve } from './serve.mjs';
import { pngSize } from '../lib/format.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const DRIVER = path.join(HERE, '..', 'driver.mjs');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// startDriver({ viewport, appUrl, parent }) — a driver in a fresh 0700
// directory, with the file chooser's files in <dir>/files (0700, as
// device_check makes it) and the downloads in <dir>/downloads; resolves once
// it answers ping.
async function startDriver({ viewport = 'phone', appUrl, parent = process.pid, shotWidth, typeDelay = 5, extra = [] } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pl-web-test-'));
  const socket = path.join(dir, 'driver.sock');
  const filesDir = path.join(dir, 'files');
  const downloadsDir = path.join(dir, 'downloads');
  fs.mkdirSync(filesDir, { mode: 0o700 });
  const width = shotWidth ?? (viewport === 'desktop' ? 1280 : 540);
  let logText = '';
  const proc = spawn(
    process.execPath,
    [DRIVER, '--socket', socket, '--parent', String(parent), '--app-url', appUrl, '--allowed-origins', '',
      '--viewport', viewport, '--shot-width', String(width), '--type-delay', String(typeDelay),
      '--files-dir', filesDir, '--downloads-dir', downloadsDir, ...extra],
    { stdio: ['ignore', 'ignore', 'pipe'] },
  );
  proc.stderr.on('data', (c) => (logText += c));
  const exited = new Promise((r) => proc.on('exit', (code) => r(code)));
  const d = {
    dir,
    socket,
    filesDir,
    downloadsDir,
    proc,
    exited,
    log: () => logText,
    call: (body, timeoutMs = 60000) => call(socket, body, timeoutMs),
    shotPath: (name) => path.join(dir, name),
  };
  for (let i = 0; i < 120; i++) {
    if (proc.exitCode !== null) throw new Error(`the driver exited at start: ${logText}`);
    try {
      const r = await d.call({ cmd: 'ping' }, 2000);
      if (r.ok) return d;
    } catch {}
    await sleep(250);
  }
  throw new Error(`the driver never answered: ${logText}`);
}

function call(socketPath, body, timeoutMs) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(body);
    const req = http.request(
      { socketPath, path: '/', method: 'POST', headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) }, timeout: timeoutMs },
      (res) => {
        let s = '';
        res.setEncoding('utf8');
        res.on('data', (c) => (s += c));
        res.on('end', () => {
          try {
            resolve(JSON.parse(s));
          } catch (e) {
            reject(e);
          }
        });
      },
    );
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.on('error', reject);
    req.end(data);
  });
}

async function stopDriver(d) {
  if (!d) return;
  if (d.proc.exitCode === null) {
    await d.call({ cmd: 'quit' }, 5000).catch(() => {});
    await Promise.race([d.exited, sleep(10000)]);
    if (d.proc.exitCode === null) d.proc.kill('SIGKILL');
  }
  fs.rmSync(d.dir, { recursive: true, force: true });
}

// ok(reply) — the reply's facts, or a failed assertion with its error.
function ok(r) {
  assert.equal(r.ok, true, `driver error: ${r.error}`);
  return r;
}

const evalIn = async (d, expr) => ok(await d.call({ cmd: 'eval', expr })).value;

// hintBox(d, text, mode) — the screenshot-px box of the hint line for text.
async function hintBox(d, text, mode = 'text') {
  const { lines } = ok(await d.call({ cmd: 'hints', mode, persona: true }));
  const line = lines.find((l) => l.startsWith(`- "${text}"`));
  assert.ok(line, `no hint for "${text}" in:\n${lines.join('\n')}`);
  const m = line.match(/@ \[(\d+),(\d+) - (\d+),(\d+)\]$/);
  return { x1: +m[1], y1: +m[2], x2: +m[3], y2: +m[4], cx: Math.round((+m[1] + +m[3]) / 2), cy: Math.round((+m[2] + +m[4]) / 2) };
}

async function tapText(d, text) {
  const b = await hintBox(d, text);
  return ok(await d.call({ cmd: 'act', type: 'tap', x: b.cx, y: b.cy, persona: true }));
}

async function fresh(d) {
  ok(await d.call({ cmd: 'context_new' }));
  ok(await d.call({ cmd: 'start' }));
  assert.equal(ok(await d.call({ cmd: 'ready', timeout_s: 10 })).ready, true);
  ok(await d.call({ cmd: 'shot', path: d.shotPath('first.png'), persona: true }));
}

let srv;
let APP;
let phone;

before(async () => {
  srv = await serve();
  APP = `http://127.0.0.1:${srv.port}/`;
  phone = await startDriver({ appUrl: APP });
});

after(async () => {
  await stopDriver(phone);
  await srv.close();
});

test('device: a phone is 412x839 CSS px, and the screenshot is 540 px wide at any font scale', async () => {
  const dev = ok(await phone.call({ cmd: 'device' }));
  assert.deepEqual([dev.css_w, dev.css_h, dev.shot_w, dev.name], [412, 839, 540, 'Pixel 7']);
  await fresh(phone);
  const r = ok(await phone.call({ cmd: 'shot', path: phone.shotPath('s1.png'), persona: true }));
  assert.deepEqual(pngSize(fs.readFileSync(phone.shotPath('s1.png'))), { width: 540, height: dev.shot_h });
  assert.deepEqual([r.w, r.h, r.reused], [540, dev.shot_h, false]);
  ok(await phone.call({ cmd: 'profile', font_scale: 1.3, dark: false }));
  ok(await phone.call({ cmd: 'shot', path: phone.shotPath('s13.png'), persona: true }));
  assert.equal(pngSize(fs.readFileSync(phone.shotPath('s13.png'))).width, 540);
  ok(await phone.call({ cmd: 'profile', font_scale: 1.0, dark: false }));
});

test('hints: visible text in screenshot px, no developer identifiers, nothing hidden or below the fold', async () => {
  await fresh(phone);
  const text = ok(await phone.call({ cmd: 'hints', mode: 'text', persona: true })).lines;
  const all = text.join('\n');
  const save = await hintBox(phone, 'Save note');
  assert.ok(save.x2 > save.x1 && save.y2 > save.y1 && save.x2 <= 540, all);
  for (const s of ['dev-save-id', 'dev-save-class', 'dev-save-testid', 'dev-save-title', 'dev-page-title', 'Hidden text', 'Invisible text', 'Transparent text', 'Covered text', 'Below the fold', 'etykieta']) {
    assert.ok(!all.includes(s), `"${s}" must not be in the hints:\n${all}`);
  }
  assert.ok(all.includes('"Prefilled value"'), all);
  assert.ok(all.includes('"Search notes"'), all);
  const full = ok(await phone.call({ cmd: 'hints', mode: 'full', persona: true })).lines.join('\n');
  assert.match(full, /^- \(etykieta dostępności: "Close menu"\) @ \[\d+,\d+ - \d+,\d+\]$/m);
  assert.deepEqual(ok(await phone.call({ cmd: 'hints', mode: 'none', persona: true })).lines, []);
});

test('hints: an SVG icon\'s title, description, style, script and metadata never reach the hints or ui_nodes', async () => {
  await fresh(phone);
  const text = ok(await phone.call({ cmd: 'hints', mode: 'text', persona: true })).lines.join('\n');
  const full = ok(await phone.call({ cmd: 'hints', mode: 'full', persona: true })).lines.join('\n');
  const { tsv } = ok(await phone.call({ cmd: 'nodes' }));
  for (const [name, out] of [['text hints', text], ['full hints', full], ['ui_nodes', tsv]]) {
    for (const s of ['svg-title-dev', 'svg-desc-dev', 'svg-meta-dev', 'svg-script-dev', 'cls-dev', 'fill:']) {
      assert.ok(!out.includes(s), `"${s}" must not be in the ${name}:\n${out}`);
    }
  }
  // An SVG's own <text> is visible text.
  assert.match(text, /^- "Go" @ /m);
  assert.match(text, /^- "Star" @ /m);
});

test('hints: an icon font\'s ligature word is a picture, not text; the button\'s own words stay', async () => {
  await fresh(phone);
  const text = ok(await phone.call({ cmd: 'hints', mode: 'text', persona: true })).lines.join('\n');
  assert.ok(!text.includes('shopping_cart'), `the icon's ligature word must not be in the hints:\n${text}`);
  assert.match(text, /^- "Basket 2" @ /m);
});

test('tap: at the centre of a hint box it hits the button', async () => {
  await fresh(phone);
  const r = await tapText(phone, 'Save note');
  assert.equal(r.dialog, undefined);
  assert.equal(await evalIn(phone, "document.getElementById('status').textContent"), 'Saved');
});

test('type: every character arrives as given', async () => {
  await fresh(phone);
  await evalIn(phone, "document.getElementById('note').focus()");
  const t = 'Zażółć gęślą jaźń „cytat” — 😀';
  ok(await phone.call({ cmd: 'act', type: 'type', text: t, persona: true }));
  assert.equal(await evalIn(phone, "document.getElementById('note').value"), t);
});

test('back: a link and back again, and nowhere to go from the first page', async () => {
  await fresh(phone);
  await tapText(phone, 'Go to page two');
  await sleep(500);
  assert.match(await evalIn(phone, 'location.pathname'), /page2\.html$/);
  const b = ok(await phone.call({ cmd: 'act', type: 'back', persona: true }));
  assert.equal(b.history, undefined);
  await sleep(500);
  assert.equal(await evalIn(phone, 'location.pathname'), '/');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'back', persona: true })).history, false);
});

test('message boxes: confirm, prompt and alert are told in notes and answered with enter and back', async () => {
  await fresh(phone);
  const box = await hintBox(phone, 'Delete note');
  const t0 = Date.now();
  const r = ok(await phone.call({ cmd: 'act', type: 'tap', x: box.cx, y: box.cy, persona: true }));
  assert.ok(Date.now() - t0 < 2500, `the tap took ${Date.now() - t0} ms`);
  assert.deepEqual(r.dialog, { type: 'confirm', message: 'Delete this note?', default: '' });
  assert.deepEqual(ok(await phone.call({ cmd: 'notes', persona: true })).dialog, { type: 'confirm', message: 'Delete this note?', default: '' });
  const s = ok(await phone.call({ cmd: 'shot', path: phone.shotPath('dialog.png'), persona: true }));
  assert.ok(pngSize(fs.readFileSync(phone.shotPath('dialog.png'))), 'a PNG while the box is open');
  assert.equal(s.w, 540);
  assert.deepEqual(ok(await phone.call({ cmd: 'hints', mode: 'text', persona: true })).lines, []);
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'tap', x: 10, y: 10, persona: true })).refused, 'dialog');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'enter', persona: true })).answered, 'accepted');
  assert.equal(await evalIn(phone, "document.getElementById('answer').textContent"), 'confirmed');
  assert.equal(ok(await phone.call({ cmd: 'notes', persona: true })).dialog, null);

  ok(await phone.call({ cmd: 'act', type: 'tap', x: box.cx, y: box.cy, persona: true }));
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'back', persona: true })).answered, 'dismissed');
  assert.equal(await evalIn(phone, "document.getElementById('answer').textContent"), 'cancelled');

  const ask = await hintBox(phone, 'Ask name');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'tap', x: ask.cx, y: ask.cy, persona: true })).dialog.default, 'Ala Kowalska');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: 'Ala', persona: true })).prompt_text, true);
  assert.equal(ok(await phone.call({ cmd: 'notes', persona: true })).dialog.default, 'Ala');
  ok(await phone.call({ cmd: 'act', type: 'enter', persona: true }));
  assert.equal(await evalIn(phone, "document.getElementById('answer').textContent"), 'prompt: Ala');

  const al = await hintBox(phone, 'Show alert');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'tap', x: al.cx, y: al.cy, persona: true })).dialog.type, 'alert');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'enter', persona: true })).answered, 'accepted');
  assert.equal(await evalIn(phone, "document.getElementById('answer').textContent"), 'alerted');
});

test('storage: localStorage survives a restart and a profile change, and a new context wipes it', async () => {
  await fresh(phone);
  await tapText(phone, 'Count up');
  await tapText(phone, 'Count up');
  assert.equal(await evalIn(phone, "localStorage.getItem('n')"), '2');
  ok(await phone.call({ cmd: 'pages_close' }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "localStorage.getItem('n')"), '2');
  ok(await phone.call({ cmd: 'profile', font_scale: 1.3, dark: true }));
  ok(await phone.call({ cmd: 'pages_close' }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "document.getElementById('count').textContent"), 'count: 2');
  ok(await phone.call({ cmd: 'profile', font_scale: 1.0, dark: false }));
  ok(await phone.call({ cmd: 'context_new' }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "document.getElementById('count').textContent"), 'count: 0');
});

test('profile: dark mode and the font scale as a zoom that reflows', async () => {
  await fresh(phone);
  ok(await phone.call({ cmd: 'profile', font_scale: 1.3, dark: true }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "document.getElementById('theme').textContent"), 'theme: dark');
  assert.equal(await evalIn(phone, 'innerWidth'), 317);
  assert.equal(await evalIn(phone, "document.getElementById('width').textContent"), 'narrow');
  ok(await phone.call({ cmd: 'profile', font_scale: 1.0, dark: false }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "document.getElementById('theme').textContent"), 'theme: light');
  assert.equal(await evalIn(phone, 'innerWidth'), 412);
  assert.equal(await evalIn(phone, "document.getElementById('width').textContent"), 'wide');
});

test('video: a recording of the page lands in the file given', async () => {
  await fresh(phone);
  const file = phone.shotPath('video.webm');
  ok(await phone.call({ cmd: 'video_start', path: file }));
  await tapText(phone, 'Save note');
  ok(await phone.call({ cmd: 'act', type: 'scroll', direction: 'down', persona: true }));
  await sleep(800);
  const r = ok(await phone.call({ cmd: 'video_stop' }));
  assert.equal(r.path, file);
  assert.ok(fs.statSync(file).size > 1000, 'a non-empty video');
  // The frame is the viewport, not the page shrunk into a corner of a bigger
  // grey video (frames are never scaled up). Needs ffprobe; CI may lack it.
  const probe = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0',
    '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  if (probe.error) return;
  const vw = await evalIn(phone, 'innerWidth');
  const vh = await evalIn(phone, 'innerHeight');
  const even = (n) => n - (n % 2);
  assert.equal(probe.stdout.trim(), `${even(vw)},${even(vh)}`);
});

test('scroll: a touch drag moves the page, down and back up', async () => {
  await fresh(phone);
  ok(await phone.call({ cmd: 'act', type: 'scroll', direction: 'down', persona: true }));
  await sleep(600);
  const y = await evalIn(phone, 'scrollY');
  assert.ok(y > 100, `scrollY ${y}`);
  ok(await phone.call({ cmd: 'act', type: 'scroll', direction: 'up', persona: true }));
  await sleep(600);
  assert.ok((await evalIn(phone, 'scrollY')) < y);
});

test('tabs: a link that opens a tab makes it the active page, and back closes it', async () => {
  await fresh(phone);
  const r = await tapText(phone, 'Open help in a tab');
  assert.equal(r.popup, 'opened');
  assert.match(await evalIn(phone, 'location.pathname'), /page2\.html$/);
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'back', persona: true })).popup, 'closed');
  assert.equal(await evalIn(phone, 'location.pathname'), '/');
});

test('tabs: a tab opened blank whose address is set a moment later becomes the active page', async () => {
  await fresh(phone);
  // Seen at the next action: its reply says the tab opened.
  const r = await tapText(phone, 'Open report');
  assert.equal(r.popup, undefined, 'still blank when the tap returns');
  await sleep(1300);
  const n = ok(await phone.call({ cmd: 'act', type: 'scroll', direction: 'down', persona: true }));
  assert.equal(n.popup, 'opened', JSON.stringify(n));
  assert.match(await evalIn(phone, 'location.pathname'), /page2\.html$/);
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'back', persona: true })).popup, 'closed');
  assert.equal(await evalIn(phone, 'location.pathname'), '/');
  // Seen at the next screenshot: the persona sees the tab.
  await evalIn(phone, 'scrollTo(0, 0)');
  await tapText(phone, 'Open report');
  await sleep(1300);
  ok(await phone.call({ cmd: 'shot', path: phone.shotPath('late-tab.png'), persona: true }));
  assert.match(await evalIn(phone, 'location.pathname'), /page2\.html$/);
  ok(await phone.call({ cmd: 'act', type: 'back', persona: true }));
});

test('navigation: a link out of the app is refused and the page stays', async () => {
  await fresh(phone);
  await evalIn(phone, "document.getElementById('status').textContent = 'still here'");
  const r = await tapText(phone, 'External site');
  assert.equal(r.blocked, true);
  assert.equal(r.popup, undefined);
  assert.equal(await evalIn(phone, "document.getElementById('status').textContent"), 'still here');
  assert.equal(await evalIn(phone, 'location.origin'), APP.replace(/\/$/, ''));
  assert.ok(!JSON.stringify(r).includes('example.com'), 'no URL in a reply');
  const g = await phone.call({ cmd: 'goto', url: 'https://example.com/' });
  assert.equal(g.ok, false);
});

test('navigation: a same-origin link that redirects out of the app is refused, and the page comes back', async () => {
  const other = await serve();
  try {
    await fresh(phone);
    const away = `http://127.0.0.1:${other.port}/page2.html`;
    await evalIn(phone, `document.getElementById('to-redir').href = '/redirect?to=' + encodeURIComponent(${JSON.stringify(away)})`);
    const r = await tapText(phone, 'Sign in elsewhere');
    assert.equal(r.blocked, true, JSON.stringify(r));
    assert.ok(!JSON.stringify(r).includes(String(other.port)), 'no URL in a reply');
    assert.equal(await evalIn(phone, 'location.origin'), APP.replace(/\/$/, ''));
    assert.equal(await evalIn(phone, 'location.pathname'), '/');
    assert.ok((await hintBox(phone, 'Save note')).x2 > 0);
    // The same through goto, the hooks' way in.
    const g = await phone.call({ cmd: 'goto', url: `/redirect?to=${encodeURIComponent(away)}` });
    assert.equal(g.ok, false);
    assert.equal(await evalIn(phone, 'location.origin'), APP.replace(/\/$/, ''));
  } finally {
    await other.close();
  }
});

test('select: a list inside a modal dialog leaves the dialog open', async () => {
  await fresh(phone);
  await tapText(phone, 'Open form');
  assert.equal(await evalIn(phone, "document.getElementById('form-dlg').open"), true);
  const box = await hintBox(phone, 'Small');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'tap', x: box.cx, y: box.cy, persona: true })).picker, 'select');
  assert.equal(await evalIn(phone, "document.getElementById('form-dlg').open"), true, 'open after the tap');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: 'Large', persona: true })).selected, 'Large');
  assert.equal(await evalIn(phone, "document.getElementById('form-dlg').open"), true, 'open after the choice');
  assert.equal(await evalIn(phone, "document.getElementById('size-out').textContent"), 'size: large');
});

test('type: a message box that opens mid-text stops the typing', async () => {
  await fresh(phone);
  await evalIn(phone, "document.getElementById('trap').focus()");
  const r = ok(await phone.call({ cmd: 'act', type: 'type', text: 'abcdefgh', persona: true }));
  assert.equal(r.dialog && r.dialog.message, 'Three!');
  assert.equal(r.typed, 3, 'how much of the text went in before the box');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'enter', persona: true })).answered, 'accepted');
  await sleep(800);
  assert.equal(await evalIn(phone, "document.getElementById('trap').value"), 'abc');
});

test('type: a typing that runs out of time stops, before the next command runs', async () => {
  const d = await startDriver({ appUrl: APP, typeDelay: 100, extra: ['--type-timeout-ms', '700'] });
  try {
    await fresh(d);
    await evalIn(d, "document.getElementById('note').focus()");
    const r = await d.call({ cmd: 'act', type: 'type', text: 'x'.repeat(40), persona: true });
    assert.equal(r.ok, false);
    const v1 = await evalIn(d, "document.getElementById('note').value");
    await sleep(1000);
    const v2 = await evalIn(d, "document.getElementById('note').value");
    assert.equal(v2, v1, 'nothing typed after the reply');
    assert.ok(v1.length > 0 && v1.length < 40, `typed ${v1.length}`);
  } finally {
    await stopDriver(d);
  }
});

test('select: the list is told in notes, and type picks from it', async () => {
  await fresh(phone);
  const box = await hintBox(phone, 'Apple');
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'tap', x: box.cx, y: box.cy, persona: true })).picker, 'select');
  assert.deepEqual(ok(await phone.call({ cmd: 'notes', persona: true })).picker, {
    type: 'select',
    options: [
      { label: 'Apple', selected: true },
      { label: 'Banana', selected: false },
      { label: 'Cherry', selected: false },
    ],
  });
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: 'Banana', persona: true })).selected, 'Banana');
  assert.equal(await evalIn(phone, "document.getElementById('fruit-out').textContent"), 'fruit: banana');
  assert.equal(ok(await phone.call({ cmd: 'notes', persona: true })).picker, null);
  const again = await hintBox(phone, 'Banana');
  ok(await phone.call({ cmd: 'act', type: 'tap', x: again.cx, y: again.cy, persona: true }));
  assert.deepEqual(ok(await phone.call({ cmd: 'act', type: 'type', text: 'Kiwi', persona: true })).options, ['Apple', 'Banana', 'Cherry']);
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'back', persona: true })).closed, 'picker');
});

test('date: a date field is filled with what is typed', async () => {
  await fresh(phone);
  const at = await evalIn(phone, "(() => { const r = document.getElementById('when').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()");
  const k = 540 / 412;
  const r = ok(await phone.call({ cmd: 'act', type: 'tap', x: Math.round(at[0] * k), y: Math.round(at[1] * k), persona: true }));
  assert.equal(r.picker, 'date');
  // The example is today by the page's own clock, not a fixed date.
  const today = await evalIn(phone, "(() => { const d = new Date(); const p = (n) => String(n).padStart(2, '0'); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`; })()");
  assert.deepEqual(ok(await phone.call({ cmd: 'notes', persona: true })).picker, { type: 'date', example: today });
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: '2026-11-21', persona: true })).filled, true);
  assert.equal(await evalIn(phone, "document.getElementById('when').value"), '2026-11-21');
});

test('paste: the clipboard set by a hook goes into the focused field', async () => {
  await fresh(phone);
  ok(await phone.call({ cmd: 'clipboard', text: 'Kopiuj ąę' }));
  await tapText(phone, 'Paste here');
  const r = ok(await phone.call({ cmd: 'act', type: 'paste', persona: true }));
  assert.equal(r.pasted, undefined);
  assert.equal(await evalIn(phone, "document.getElementById('paste-here').value"), 'Kopiuj ąę');
});

test('paste: a fresh context forgets the clipboard', async () => {
  await fresh(phone);
  ok(await phone.call({ cmd: 'clipboard', text: 'Kopiuj ąę' }));
  await fresh(phone); // context_new
  await tapText(phone, 'Paste here');
  const r = ok(await phone.call({ cmd: 'act', type: 'paste', persona: true }));
  assert.equal(r.pasted, false);
  assert.equal(await evalIn(phone, "document.getElementById('paste-here').value"), '');
});

test('delete: Backspace erases before the cursor; a typed "\\b" is Backspace too, not a character', async () => {
  await fresh(phone);
  await tapText(phone, 'Paste here');
  ok(await phone.call({ cmd: 'act', type: 'type', text: 'Nasze przygody', persona: true }));
  ok(await phone.call({ cmd: 'act', type: 'delete', count: 8, persona: true }));
  assert.equal(await evalIn(phone, "document.getElementById('paste-here').value"), 'Nasze ');
  ok(await phone.call({ cmd: 'act', type: 'type', text: 'ab\b\bKuchnia\u0007', persona: true }));
  assert.equal(await evalIn(phone, "document.getElementById('paste-here').value"), 'Nasze Kuchnia');
  ok(await phone.call({ cmd: 'act', type: 'delete', count: 500, persona: true }));
  assert.equal(await evalIn(phone, "document.getElementById('paste-here').value"), '');
});

test('delete: with no field in focus nothing is erased, and the reply says so', async () => {
  await fresh(phone);
  const r = ok(await phone.call({ cmd: 'act', type: 'delete', count: 3, persona: true }));
  assert.equal(r.no_field, true);
  assert.equal(r.deleted, 0);
});

test('date: text the field cannot hold is answered with today as the example, and the field is left as it was', async () => {
  await fresh(phone);
  const today = await evalIn(phone, "(() => { const d = new Date(); const p = (n) => String(n).padStart(2, '0'); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`; })()");
  const tapField = async () => {
    const at = await evalIn(phone, "(() => { const r = document.getElementById('when').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()");
    const k = 540 / 412;
    ok(await phone.call({ cmd: 'act', type: 'tap', x: Math.round(at[0] * k), y: Math.round(at[1] * k), persona: true }));
  };
  for (const bad of ['next Friday', '15/01/2026']) {
    await tapField();
    const r = ok(await phone.call({ cmd: 'act', type: 'type', text: bad, persona: true }));
    assert.equal(r.filled, false, bad);
    assert.equal(r.example, today);
    assert.equal(await evalIn(phone, "document.getElementById('when').value"), '');
  }
  await tapField();
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: today, persona: true })).filled, true);
  assert.equal(await evalIn(phone, "document.getElementById('when').value"), today);
  // a field that holds a date keeps it when the text is refused
  await tapField();
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: 'next Friday', persona: true })).filled, false);
  assert.equal(await evalIn(phone, "document.getElementById('when').value"), today);
  // the same value in another form is accepted, not refused as unchanged
  await evalIn(phone, "(() => { const c = document.createElement('input'); c.type = 'color'; c.id = 'col'; c.value = '#ff0000'; c.style.cssText = 'position:fixed;top:110px;left:10px;width:200px;height:40px;z-index:9'; const d = document.createElement('input'); d.type = 'datetime-local'; d.id = 'dt'; d.value = '2026-01-15T14:30'; d.style.cssText = 'position:fixed;top:160px;left:10px;width:300px;height:40px;z-index:9'; document.body.append(c, d); return 1; })()");
  const kk = 540 / 412;
  ok(await phone.call({ cmd: 'act', type: 'tap', x: Math.round(110 * kk), y: Math.round(130 * kk), persona: true }));
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: '#FF0000', persona: true })).filled, true);
  assert.equal(await evalIn(phone, "document.getElementById('col').value"), '#ff0000');
  ok(await phone.call({ cmd: 'act', type: 'tap', x: Math.round(160 * kk), y: Math.round(180 * kk), persona: true }));
  assert.equal(ok(await phone.call({ cmd: 'act', type: 'type', text: '2026-01-15T14:30:00', persona: true })).filled, true);
  assert.equal(await evalIn(phone, "document.getElementById('dt').value"), '2026-01-15T14:30');
  // a time field
  await evalIn(phone, "(() => { const t = document.createElement('input'); t.type = 'time'; t.id = 'at'; t.style.cssText = 'position:fixed;top:60px;left:10px;width:200px;height:40px;z-index:9'; document.body.appendChild(t); return 1; })()");
  const k = 540 / 412;
  ok(await phone.call({ cmd: 'act', type: 'tap', x: Math.round(110 * k), y: Math.round(80 * k), persona: true }));
  const rt = ok(await phone.call({ cmd: 'act', type: 'type', text: 'noon', persona: true }));
  assert.equal(rt.filled, false);
  assert.match(rt.example, /^\d\d:\d\d$/);
  assert.equal(await evalIn(phone, "document.getElementById('at').value"), '');
});

test('locale: the page sees the language set', async () => {
  await fresh(phone);
  ok(await phone.call({ cmd: 'locale', locale: 'pl-PL' }));
  ok(await phone.call({ cmd: 'start' }));
  assert.equal(await evalIn(phone, "document.getElementById('lang').textContent"), 'lang: pl-PL');
  ok(await phone.call({ cmd: 'locale', locale: '' }));
});

// --- file uploads and downloads ---------------------------------------------

const REPORT_BYTES = fs.statSync(path.join(HERE, 'fixtures', 'report.txt')).size;

// putFiles(d, files) — the file chooser's files are exactly these: { name: content }.
function putFiles(d, files) {
  for (const f of fs.readdirSync(d.filesDir)) fs.rmSync(path.join(d.filesDir, f), { force: true });
  for (const [name, content] of Object.entries(files)) fs.writeFileSync(path.join(d.filesDir, name), content);
}

async function openUpload(d) {
  await fresh(d);
  ok(await d.call({ cmd: 'goto', url: '/upload.html' }));
  ok(await d.call({ cmd: 'shot', path: d.shotPath('upload.png'), persona: true }));
}

const notesOf = async (d) => ok(await d.call({ cmd: 'notes', persona: true }));
const actOf = async (d, body) => ok(await d.call({ cmd: 'act', ...body, persona: true }));

// boxCentre(d, id) — the centre of an element in screenshot px.
async function boxCentre(d, id) {
  const [x, y, w] = await evalIn(d, `(() => { const r = document.getElementById(${JSON.stringify(id)}).getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2, innerWidth]; })()`);
  return { x: Math.round((x * 540) / w), y: Math.round((y * 540) / w) };
}

// downloadsNoted(d, ms) — the downloads notes tells, polled until there are some.
async function downloadsNoted(d, ms = 5000) {
  const deadline = Date.now() + ms;
  for (;;) {
    const { downloads } = await notesOf(d);
    if (downloads.length || Date.now() > deadline) return downloads;
    await sleep(200);
  }
}

test('file chooser: a dropzone that clicks a hidden input opens it, and type picks a file by name', async () => {
  putFiles(phone, { 'a.zip': 'abc', 'Photo.JPG': 'jpegdata' });
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Tap to choose a file')).chooser, 'opened');
  assert.deepEqual((await notesOf(phone)).picker, { type: 'file', files: ['Photo.JPG', 'a.zip'], multiple: false });
  assert.equal((await actOf(phone, { type: 'type', text: 'photo' })).picked, 'Photo.JPG');
  assert.equal(await evalIn(phone, "document.getElementById('out').textContent"), 'Photo.JPG 8');
  assert.equal((await notesOf(phone)).picker, null);
});

test('file chooser: a name it does not have lists the files and leaves it open; back closes it', async () => {
  putFiles(phone, { 'a.zip': 'abc', 'Photo.JPG': 'jpegdata' });
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Tap to choose a file')).chooser, 'opened');
  assert.deepEqual((await actOf(phone, { type: 'type', text: 'kiwi' })).files, ['Photo.JPG', 'a.zip']);
  assert.equal((await notesOf(phone)).picker.type, 'file', 'still open');
  assert.equal((await actOf(phone, { type: 'back' })).closed, 'chooser');
  assert.equal(await evalIn(phone, "document.getElementById('out').textContent"), 'cancelled');
  assert.equal((await notesOf(phone)).picker, null);
  assert.match(await evalIn(phone, 'location.pathname'), /upload\.html$/, 'back left the page where it was');
});

test('file chooser: a same-document step (pushState) while it is open keeps it, and the pick still lands', async () => {
  putFiles(phone, { 'a.zip': 'abc' });
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Choose, then next step')).chooser, 'opened');
  await sleep(700);
  assert.equal(await evalIn(phone, 'location.search'), '?step=2');
  assert.equal((await notesOf(phone)).picker?.type, 'file', 'still open after the step');
  assert.equal((await actOf(phone, { type: 'type', text: 'a.zip' })).picked, 'a.zip');
  assert.equal(await evalIn(phone, "document.getElementById('out').textContent"), 'a.zip 3');
});

test('file chooser: a new page loaded while it is open drops it, and type goes to the page', async () => {
  putFiles(phone, { 'a.zip': 'abc' });
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Choose, then reload')).chooser, 'opened');
  await sleep(1500);
  assert.equal(await evalIn(phone, 'location.search'), '?reloaded=1');
  assert.equal((await notesOf(phone)).picker, null);
  assert.equal((await actOf(phone, { type: 'type', text: 'a.zip' })).picked, undefined);
});

test('file chooser: an input the page never added to the document still takes the pick', async () => {
  putFiles(phone, { 'a.zip': 'abc' });
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Choose a detached file')).chooser, 'opened');
  assert.equal((await notesOf(phone)).picker?.type, 'file');
  assert.equal((await actOf(phone, { type: 'type', text: 'a.zip' })).picked, 'a.zip');
  assert.equal(await evalIn(phone, "document.getElementById('out').textContent"), 'detached a.zip');
});

test('file chooser: a tap on a visible multiple input opens it, and another action closes it', async () => {
  putFiles(phone, { 'a.zip': 'abc' });
  await openUpload(phone);
  const at = await boxCentre(phone, 'direct');
  const r = await actOf(phone, { type: 'tap', x: at.x, y: at.y });
  assert.equal(r.chooser, 'opened');
  assert.equal(r.picker, undefined, 'a file input is not a picker any more');
  assert.equal((await notesOf(phone)).picker.multiple, true);
  await actOf(phone, { type: 'scroll', direction: 'down' });
  assert.equal((await notesOf(phone)).picker, null);
  assert.equal(await evalIn(phone, "document.getElementById('out2').textContent"), '', 'no file was set');
});

test('file chooser: with no files it offers none, and a hook that acts forgets it', async () => {
  putFiles(phone, {});
  await openUpload(phone);
  assert.equal((await tapText(phone, 'Tap to choose a file')).chooser, 'opened');
  assert.deepEqual((await notesOf(phone)).picker.files, []);
  assert.deepEqual((await actOf(phone, { type: 'type', text: 'a.zip' })).files, []);
  ok(await phone.call({ cmd: 'goto', url: '/upload.html' }));
  assert.equal((await notesOf(phone)).picker, null);
});

test('download: a link with download is saved, told once by notes, and a second one gets a name of its own', async () => {
  await openUpload(phone);
  assert.deepEqual((await tapText(phone, 'Get report')).downloaded, ['report.txt']);
  assert.deepEqual((await notesOf(phone)).downloads, [{ name: 'report.txt', bytes: REPORT_BYTES, size: `${REPORT_BYTES} B` }]);
  assert.deepEqual((await notesOf(phone)).downloads, [], 'told once');
  assert.deepEqual((await tapText(phone, 'Get report')).downloaded, ['report (1).txt']);
  for (const n of ['report.txt', 'report (1).txt']) {
    assert.equal(fs.statSync(path.join(phone.downloadsDir, n)).size, REPORT_BYTES, n);
  }
});

test('download: a file the page makes and hands to a programmatic link', async () => {
  await openUpload(phone);
  await tapText(phone, 'Make PDF');
  assert.deepEqual(await downloadsNoted(phone), [{ name: 'ksiazka.pdf', bytes: 5000, size: '5 kB' }]);
  assert.equal(fs.statSync(path.join(phone.downloadsDir, 'ksiazka.pdf')).size, 5000);
});

test('download: a PDF link that opens a new tab is saved, and the blank tab is closed', async () => {
  await openUpload(phone);
  const before = phone.log().split('closed a new tab that stayed blank').length;
  const r = await tapText(phone, 'Open the PDF');
  assert.equal(r.blocked, undefined, 'the link does not leave the app');
  assert.equal(r.popup, undefined, 'no tab became the active page');
  const got = await downloadsNoted(phone);
  assert.deepEqual(got.map((x) => x.name), ['doc.pdf']);
  assert.equal(got[0].bytes, fs.statSync(path.join(HERE, 'fixtures', 'doc.pdf')).size);
  // The next screenshot decides the tab that is still blank.
  ok(await phone.call({ cmd: 'shot', path: phone.shotPath('after-pdf.png'), persona: true }));
  await sleep(200);
  assert.equal(phone.log().split('closed a new tab that stayed blank').length, before + 1, phone.log());
  assert.match(await evalIn(phone, 'location.pathname'), /upload\.html$/, 'the app page is the active one');
  assert.equal((await actOf(phone, { type: 'back' })).popup, undefined, 'no tab left to close');
});

test('download: a fresh context empties the downloads', async () => {
  await openUpload(phone);
  await tapText(phone, 'Get report');
  assert.ok(fs.existsSync(path.join(phone.downloadsDir, 'report.txt')));
  ok(await phone.call({ cmd: 'context_new' }));
  assert.ok(!fs.existsSync(phone.downloadsDir) || fs.readdirSync(phone.downloadsDir).length === 0);
  assert.deepEqual((await notesOf(phone)).downloads, []);
});

test('uploads and downloads: no reply carries a host path', async () => {
  putFiles(phone, { 'a.zip': 'abc' });
  await openUpload(phone);
  const replies = [];
  const keep = (r) => (replies.push(r), r);
  keep(await tapText(phone, 'Tap to choose a file'));
  keep(await notesOf(phone));
  keep(await actOf(phone, { type: 'type', text: 'kiwi' }));
  keep(await actOf(phone, { type: 'type', text: 'a.zip' }));
  keep(await tapText(phone, 'Get report'));
  keep(await notesOf(phone));
  assert.equal(replies[3].picked, 'a.zip');
  for (const r of replies) {
    const s = JSON.stringify(r);
    for (const p of [phone.dir, phone.filesDir, phone.downloadsDir, os.tmpdir()]) assert.ok(!s.includes(p), `${p} in ${s}`);
  }
});

test('nodes: the hooks get CSS px, labels and the clickable flag', async () => {
  await fresh(phone);
  const { tsv } = ok(await phone.call({ cmd: 'nodes' }));
  const rows = tsv.split('\n').map((l) => l.split('\t'));
  const save = rows.find((r) => r[5] === 'Save note');
  assert.ok(save, tsv);
  assert.equal(save[0], '1');
  assert.ok(Number(save[3]) <= 412);
  assert.ok(rows.some((r) => r[6] === 'Close menu' && r[0] === '1'), tsv);
  assert.ok(!tsv.includes('dev-save'), tsv);
  const before = await evalIn(phone, "document.getElementById('status').textContent");
  assert.equal(before, 'Not saved');
  const cx = Math.round((Number(save[1]) + Number(save[3])) / 2);
  const cy = Math.round((Number(save[2]) + Number(save[4])) / 2);
  ok(await phone.call({ cmd: 'tap_css', x: cx, y: cy }));
  assert.equal(await evalIn(phone, "document.getElementById('status').textContent"), 'Saved');
});

test('desktop: 1280x720, and a mouse click works', async () => {
  const d = await startDriver({ viewport: 'desktop', appUrl: APP });
  try {
    const dev = ok(await d.call({ cmd: 'device' }));
    assert.deepEqual([dev.css_w, dev.css_h, dev.shot_w, dev.shot_h, dev.name], [1280, 720, 1280, 720, 'Desktop Chrome']);
    await fresh(d);
    await tapText(d, 'Save note');
    assert.equal(await evalIn(d, "document.getElementById('status').textContent"), 'Saved');
    ok(await d.call({ cmd: 'act', type: 'scroll', direction: 'down', persona: true }));
    assert.ok((await evalIn(d, 'scrollY')) > 100);
  } finally {
    await stopDriver(d);
  }
});

test('desktop: a mouse drag that starts over a sandboxed iframe returns, and the next actions run', async () => {
  // Playwright's own mouse drag never returned over a framed preview
  // (an iframe with sandbox=""), and every mouse action after it hung.
  const d = await startDriver({ viewport: 'desktop', appUrl: APP });
  try {
    await fresh(d);
    ok(await d.call({ cmd: 'goto', url: '/iframe.html' }));
    await sleep(500);
    const box = await evalIn(d, "(() => { const r = document.getElementById('preview').getBoundingClientRect(); return [Math.round(r.left + r.width / 2), Math.round(r.top + r.height / 2), Math.round(r.top + 40)]; })()");
    for (let i = 0; i < 2; i++) {
      const t0 = Date.now();
      ok(await d.call({ cmd: 'act', type: 'swipe', x1: box[0], y1: box[1], x2: box[0], y2: box[2], persona: true }));
      assert.ok(Date.now() - t0 < 5000, `drag ${i + 1} took ${Date.now() - t0} ms`);
    }
    const t0 = Date.now();
    ok(await d.call({ cmd: 'act', type: 'scroll', direction: 'down', persona: true }));
    assert.ok(Date.now() - t0 < 5000, `the scroll after the drags took ${Date.now() - t0} ms`);
    // A pointer-driven reorder still works with the same drag.
    await evalIn(d, 'scrollTo(0, 0)');
    const li = await evalIn(d, "[...document.querySelectorAll('#list li')].map((e) => { const r = e.getBoundingClientRect(); return [Math.round(r.left + 40), Math.round(r.top + r.height / 2)]; })");
    ok(await d.call({ cmd: 'act', type: 'swipe', x1: li[1][0], y1: li[1][1], x2: li[0][0], y2: li[0][1], persona: true }));
    assert.equal(await evalIn(d, "[...document.querySelectorAll('#list li')].map((e) => e.dataset.n).join('')"), 'ba');
  } finally {
    await stopDriver(d);
  }
});

test('scroll at a point: the panel under it moves, not the page (desktop and phone)', async () => {
  const d = await startDriver({ viewport: 'desktop', appUrl: APP });
  try {
    for (const drv of [d, phone]) {
      await fresh(drv);
      ok(await drv.call({ cmd: 'goto', url: '/iframe.html' }));
      await sleep(300);
      // The pane's centre in screenshot pixels: CSS times the shot/CSS ratio.
      const [cx, cy] = await evalIn(drv, "(() => { const p = document.getElementById('pane'); p.scrollIntoView({ block: 'center' }); const r = p.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()");
      const dev = ok(await drv.call({ cmd: 'device' }));
      const k = dev.shot_w / dev.css_w;
      const y0 = await evalIn(drv, 'scrollY');
      ok(await drv.call({ cmd: 'act', type: 'scroll', direction: 'down', x: Math.round(cx * k), y: Math.round(cy * k), persona: true }));
      await sleep(400);
      assert.ok((await evalIn(drv, "document.getElementById('pane').scrollTop")) > 50, 'the pane scrolled');
      assert.equal(await evalIn(drv, 'scrollY'), y0, 'the page stayed');
    }
  } finally {
    await stopDriver(d);
  }
});

test('lifecycle: the driver stops when its session shell is gone, and on quit', async () => {
  const shell = spawn('sleep', ['60'], { stdio: 'ignore' });
  const d = await startDriver({ appUrl: APP, parent: shell.pid });
  shell.kill('SIGKILL');
  const t0 = Date.now();
  const code = await Promise.race([d.exited, sleep(5000).then(() => 'still running')]);
  assert.notEqual(code, 'still running');
  assert.ok(Date.now() - t0 < 3000, `took ${Date.now() - t0} ms`);
  assert.equal(fs.existsSync(d.socket), false);
  await stopDriver(d);

  // TERM (device_release's fallback, or Ctrl-C's INT) while recording: the
  // video is finished before the browser goes.
  const v = await startDriver({ appUrl: APP });
  await fresh(v);
  const video = path.join(os.tmpdir(), `pl-web-term-${process.pid}.webm`);
  ok(await v.call({ cmd: 'video_start', path: video }));
  await tapText(v, 'Save note');
  await sleep(1000);
  v.proc.kill('SIGTERM');
  assert.notEqual(await Promise.race([v.exited, sleep(10000).then(() => 'still running')]), 'still running');
  const webm = fs.existsSync(video) ? fs.readFileSync(video) : Buffer.alloc(0);
  fs.rmSync(video, { force: true });
  assert.ok(webm.length > 1000, `a webm after TERM (${webm.length} bytes)\n${v.log()}`);
  assert.equal(webm.readUInt32BE(0), 0x1a45dfa3, 'an EBML (WebM) header');
  await stopDriver(v);

  const q = await startDriver({ appUrl: APP });
  ok(await q.call({ cmd: 'quit' }));
  const code2 = await Promise.race([q.exited, sleep(5000).then(() => 'still running')]);
  assert.equal(code2, 0);
  assert.equal(fs.existsSync(q.socket), false);
  await stopDriver(q);
});

test('unreachable: probe fails and the app never gets ready', async () => {
  const dead = await serve();
  const url = `http://127.0.0.1:${dead.port}/`;
  await dead.close();
  const d = await startDriver({ appUrl: url });
  try {
    const p = await d.call({ cmd: 'probe' });
    assert.equal(p.ok, false);
    ok(await d.call({ cmd: 'context_new' }));
    await d.call({ cmd: 'start' });
    assert.equal(ok(await d.call({ cmd: 'ready', timeout_s: 2 })).ready, false);
    assert.deepEqual(ok(await d.call({ cmd: 'hints', mode: 'text', persona: true })).lines, []);
  } finally {
    await stopDriver(d);
  }
});

test('protocol: an unknown command and a body that is not JSON', async () => {
  const r = await phone.call({ cmd: 'fly' });
  assert.equal(r.ok, false);
  const bad = await new Promise((resolve, reject) => {
    const req = http.request({ socketPath: phone.socket, path: '/', method: 'POST' }, (res) => {
      res.resume();
      res.on('end', () => resolve(res.statusCode));
    });
    req.on('error', reject);
    req.end('not json');
  });
  assert.equal(bad, 400);
});
