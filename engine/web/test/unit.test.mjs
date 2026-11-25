// Unit tests of the web driver's pure helpers (engine/web/lib/format.mjs).
// node:test only, no browser, no dependencies:
//
//   node --test engine/web/test/unit.test.mjs
//
// The signatures these tests are written against:
//
//   normalizeText(s) -> string
//     Private-use glyphs (\p{Co}: icon fonts) dropped, every run of whitespace
//     (NBSP included) collapsed to one space, trimmed. null/undefined -> "".
//
//   formatHints(units, { mode, ratio, viewport }) -> string
//     units:    [{ text, label, box: [x1, y1, x2, y2] }]  (box in CSS px)
//     mode:     "text" | "full" | "none"  (UI_HINTS)
//     ratio:    screenshot px per CSS px: shot = Math.round(css * ratio)
//     viewport: { width, height } in CSS px; boxes are clipped to it first
//     One line per unit, joined with "\n", no trailing newline; "" for none.
//     Line format is Android's: `- "text" @ [x1,y1 - x2,y2]`, in full mode
//     `- "text" (etykieta dostępności: "label") @ […]`, and a label-only unit
//     `- (etykieta dostępności: "label") @ […]` (full mode only). Text and
//     label go through normalizeText; a unit with nothing left, or a box with
//     no area after clipping, is dropped.
//
//   formatNodesTsv(nodes) -> string
//     nodes: [{ clickable, box: [x1, y1, x2, y2], text, label }]  (CSS px)
//     One line per node: clickable(1|0) TAB x1 TAB y1 TAB x2 TAB y2 TAB text
//     TAB label, coordinates Math.round-ed, tabs and newlines inside text and
//     label become spaces. Lines joined with "\n", no trailing newline.
//
//   shotToCss(x, y, { ratio, width, height }) -> { x, y }
//     ratio = css_w / png_w (one ratio for both axes); the result is clamped
//     to [0, width - 1] and [0, height - 1]. (These tests use values that come
//     out exact, so rounding is left to the driver.)
//
//   profileViewport(base, fontScale, shotWidth) -> { viewport, screen, deviceScaleFactor }
//     base: a Playwright device descriptor or anything with
//           { viewport: { width, height }, screen: { width, height } }
//     viewport and screen = Math.round(base / fontScale) per side;
//     deviceScaleFactor = shotWidth / viewport.width.
//
//   navAllowed(url, appUrl, allowedOrigins = []) -> boolean
//     true for APP_URL's origin, for an origin in allowedOrigins (an array of
//     origin strings; compared as new URL(o).origin) and for about:blank;
//     false for everything else, javascript:, data: and unparseable URLs.
//
//   pickOption(options, text) -> option | null
//     options: [{ label, value }]. In this order: an exact case-insensitive
//     match on label or value; a case-insensitive label prefix; a
//     case-insensitive value prefix. First match in list order wins at each
//     stage; the option object itself is returned. Empty text -> null.
//
//   pickFile(names, text) -> one of names | null
//     The file a typed text means, for a file chooser. text is trimmed and both
//     sides are NFC-normalized, then: an exact match; else the only
//     case-insensitive equal name; else the only name containing the text
//     case-insensitively. Ambiguous or empty text, or no names -> null. The
//     element of names itself is returned, never the text.
//
//   safeFileName(s) -> string
//     A base name safe to write in a directory: what follows the last / or \,
//     control characters removed, leading dots stripped, at most 200
//     characters with the extension kept. Nothing left -> "download".
//
//   uniqueName(name, taken) -> string
//     taken: an iterable of existing names, compared case-insensitively and
//     NFC-normalized (macOS filesystems ignore case). name itself when free,
//     else "<stem> (n)<.ext>" with the lowest free n >= 1; only the last
//     extension is split off.
//
//   formatBytes(n) -> string | null
//     "<n> B" below 1024, "<Math.round(n/1024)> kB" below 1 MB (a kB count
//     that rounds to 1024 is shown in MB), MB and GB with toFixed(1). Anything
//     but a finite non-negative number -> null.
//
//   pngSize(buf) -> { width, height } | null
//     Reads the IHDR of a PNG Buffer; null when buf is not a PNG.

import { test } from 'node:test';
import assert from 'node:assert/strict';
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
} from '../lib/format.mjs';
import { pickerExample } from '../lib/collect.mjs';

const BIG = { width: 1000, height: 1000 };

// --- normalizeText -----------------------------------------------------------

test('normalizeText collapses whitespace and trims', () => {
  assert.equal(normalizeText('  Save \n\t  note  '), 'Save note');
  assert.equal(normalizeText('a  b'), 'a b');
});

test('normalizeText drops private-use glyphs, in the BMP and beyond', () => {
  assert.equal(normalizeText(' Save'), 'Save');
  assert.equal(normalizeText('Menu\u{f0001}'), 'Menu');
});

test('normalizeText of nothing is an empty string', () => {
  assert.equal(normalizeText(''), '');
  assert.equal(normalizeText(undefined), '');
  assert.equal(normalizeText(null), '');
});

// --- formatHints -------------------------------------------------------------

test('formatHints: ratio 0.5 halves the box, in the Android line format', () => {
  const out = formatHints([{ text: 'Save', box: [100, 200, 300, 260] }], { mode: 'text', ratio: 0.5, viewport: BIG });
  assert.equal(out, '- "Save" @ [50,100 - 150,130]');
});

test('formatHints rounds to whole screenshot pixels', () => {
  const out = formatHints([{ text: 'Save', box: [100, 200, 300, 260] }], { mode: 'text', ratio: 540 / 412, viewport: BIG });
  assert.equal(out, '- "Save" @ [131,262 - 393,341]');
});

test('formatHints: one line per unit, in order, joined by newlines', () => {
  const out = formatHints(
    [
      { text: 'Title', box: [0, 0, 100, 20] },
      { text: 'Save', box: [0, 40, 100, 60] },
    ],
    { mode: 'text', ratio: 1, viewport: BIG },
  );
  assert.equal(out, '- "Title" @ [0,0 - 100,20]\n- "Save" @ [0,40 - 100,60]');
});

test('formatHints: text mode leaves labels out, and drops a label-only unit', () => {
  const out = formatHints(
    [
      { text: 'Save', label: 'Save the note', box: [0, 0, 10, 10] },
      { text: '', label: 'Close', box: [20, 0, 30, 10] },
    ],
    { mode: 'text', ratio: 1, viewport: BIG },
  );
  assert.equal(out, '- "Save" @ [0,0 - 10,10]');
});

test('formatHints: full mode adds the label in the Android format, and keeps a label-only unit', () => {
  const out = formatHints(
    [
      { text: 'Save', label: 'Save the note', box: [0, 0, 10, 10] },
      { text: '', label: 'Close', box: [20, 0, 30, 10] },
    ],
    { mode: 'full', ratio: 1, viewport: BIG },
  );
  assert.equal(
    out,
    '- "Save" (etykieta dostępności: "Save the note") @ [0,0 - 10,10]\n' +
      '- (etykieta dostępności: "Close") @ [20,0 - 30,10]',
  );
});

test('formatHints: none mode gives an empty string', () => {
  assert.equal(formatHints([{ text: 'Save', box: [0, 0, 10, 10] }], { mode: 'none', ratio: 1, viewport: BIG }), '');
});

test('formatHints: whitespace collapsed and private-use glyphs dropped', () => {
  const out = formatHints([{ text: '   Save \n note ', box: [0, 0, 10, 10] }], { mode: 'text', ratio: 1, viewport: BIG });
  assert.equal(out, '- "Save note" @ [0,0 - 10,10]');
});

test('formatHints drops empty text and boxes with no area', () => {
  const out = formatHints(
    [
      { text: '   ', box: [0, 0, 10, 10] },
      { text: '', box: [0, 0, 10, 10] },
      { text: 'Flat', box: [0, 10, 50, 10] },
      { text: 'Thin', box: [5, 0, 5, 30] },
      { text: 'Kept', box: [0, 0, 10, 10] },
    ],
    { mode: 'full', ratio: 1, viewport: BIG },
  );
  assert.equal(out, '- "Kept" @ [0,0 - 10,10]');
});

test('formatHints clips boxes to the viewport, and drops one that lies wholly outside it', () => {
  const vp = { width: 412, height: 839 };
  const out = formatHints(
    [
      { text: 'Wide', box: [-10, 50, 600, 900] },
      { text: 'Below the fold', box: [0, 900, 100, 950] },
      { text: 'Right of it', box: [500, 10, 600, 20] },
    ],
    { mode: 'text', ratio: 1, viewport: vp },
  );
  assert.equal(out, '- "Wide" @ [0,50 - 412,839]');
});

test('formatHints of no units is an empty string', () => {
  assert.equal(formatHints([], { mode: 'text', ratio: 1, viewport: BIG }), '');
});

// --- formatNodesTsv ----------------------------------------------------------

test('formatNodesTsv: clickable, box, text, label, tab-separated', () => {
  assert.equal(
    formatNodesTsv([{ clickable: true, box: [100, 200, 300, 260], text: 'Save', label: '' }]),
    '1\t100\t200\t300\t260\tSave\t',
  );
});

test('formatNodesTsv: a node that is not clickable, with a label', () => {
  assert.equal(
    formatNodesTsv([{ clickable: false, box: [0, 0, 24, 24], text: '', label: 'Close' }]),
    '0\t0\t0\t24\t24\t\tClose',
  );
});

test('formatNodesTsv: tabs and newlines inside text and label become spaces', () => {
  const line = formatNodesTsv([{ clickable: true, box: [1, 2, 3, 4], text: 'Save\tthe\nnote', label: 'a\tb' }]);
  assert.equal(line, '1\t1\t2\t3\t4\tSave the note\ta b');
  assert.equal(line.split('\t').length, 7);
});

test('formatNodesTsv: one line per node, coordinates rounded', () => {
  const out = formatNodesTsv([
    { clickable: true, box: [10.4, 20.6, 30.5, 40], text: 'A', label: '' },
    { clickable: false, box: [0, 50, 10, 60], text: 'B', label: '' },
  ]);
  assert.deepEqual(out.split('\n'), ['1\t10\t21\t31\t40\tA\t', '0\t0\t50\t10\t60\tB\t']);
});

// --- shotToCss ---------------------------------------------------------------

test('shotToCss converts screenshot px to CSS px with the ratio', () => {
  assert.deepEqual(shotToCss(100, 200, { ratio: 0.5, width: 412, height: 839 }), { x: 50, y: 100 });
  assert.deepEqual(shotToCss(270, 540, { ratio: 412 / 540, width: 412, height: 839 }), { x: 206, y: 412 });
});

test('shotToCss clamps to [0, w-1] and [0, h-1]', () => {
  assert.deepEqual(shotToCss(1000, -5, { ratio: 1, width: 412, height: 839 }), { x: 411, y: 0 });
  assert.deepEqual(shotToCss(-3, 5000, { ratio: 1, width: 412, height: 839 }), { x: 0, y: 838 });
  assert.equal(shotToCss(540, 1100, { ratio: 412 / 540, width: 412, height: 839 }).x, 411);
});

// --- profileViewport ---------------------------------------------------------

const PIXEL_7 = { viewport: { width: 412, height: 839 }, screen: { width: 412, height: 915 }, isMobile: true, hasTouch: true };
const DESKTOP = { viewport: { width: 1280, height: 720 }, screen: { width: 1920, height: 1080 } };

test('profileViewport: phone at 1.0 is 412x839, scaled to 540 px wide shots', () => {
  const p = profileViewport(PIXEL_7, 1.0, 540);
  assert.deepEqual(p.viewport, { width: 412, height: 839 });
  assert.equal(p.deviceScaleFactor, 540 / 412);
});

test('profileViewport: phone at 1.3 is 317x645, still 540 px wide shots', () => {
  const p = profileViewport(PIXEL_7, 1.3, 540);
  assert.deepEqual(p.viewport, { width: 317, height: 645 });
  assert.equal(p.deviceScaleFactor, 540 / 317);
});

test('profileViewport: desktop with shot width 1280 has a scale factor of 1', () => {
  const p = profileViewport(DESKTOP, 1.0, 1280);
  assert.deepEqual(p.viewport, { width: 1280, height: 720 });
  assert.equal(p.deviceScaleFactor, 1);
});

test('profileViewport: the screen scales the same way as the viewport', () => {
  assert.deepEqual(profileViewport(PIXEL_7, 1.0, 540).screen, { width: 412, height: 915 });
  assert.deepEqual(profileViewport(PIXEL_7, 1.3, 540).screen, { width: 317, height: 704 });
  assert.deepEqual(profileViewport(DESKTOP, 1.0, 1280).screen, { width: 1920, height: 1080 });
});

// --- navAllowed --------------------------------------------------------------

const APP = 'http://127.0.0.1:8123/app/';

test('navAllowed: the same origin is allowed, whatever the path', () => {
  assert.equal(navAllowed('http://127.0.0.1:8123/app/notes?id=1', APP), true);
  assert.equal(navAllowed('http://127.0.0.1:8123/other', APP), true);
});

test('navAllowed: another origin is blocked', () => {
  assert.equal(navAllowed('https://example.com/', APP), false);
  assert.equal(navAllowed('https://127.0.0.1:8123/app/', APP), false);
  assert.equal(navAllowed('http://localhost:8123/app/', APP), false);
});

test('navAllowed: a different port is another origin', () => {
  assert.equal(navAllowed('http://127.0.0.1:9999/app/', APP), false);
});

test('navAllowed: the allow list lets its origins through, and only those', () => {
  const allowed = ['https://login.example.org', 'https://pay.example.net/'];
  assert.equal(navAllowed('https://login.example.org/oauth?x=1', APP, allowed), true);
  assert.equal(navAllowed('https://pay.example.net/checkout', APP, allowed), true);
  assert.equal(navAllowed('https://evil.example.org/', APP, allowed), false);
  assert.equal(navAllowed('http://login.example.org/', APP, allowed), false);
});

test('navAllowed: about:blank is allowed', () => {
  assert.equal(navAllowed('about:blank', APP), true);
});

test('navAllowed: javascript:, data: and garbage are blocked', () => {
  assert.equal(navAllowed('javascript:alert(1)', APP), false);
  assert.equal(navAllowed('data:text/html,<h1>hi</h1>', APP), false);
  assert.equal(navAllowed('not a url', APP), false);
});

// --- pickOption --------------------------------------------------------------

test('pickOption: an exact match ignoring case, on the label', () => {
  const opts = [
    { label: 'Cherry', value: 'banana-split' },
    { label: 'Banana', value: 'b' },
  ];
  assert.equal(pickOption(opts, 'banana'), opts[1]);
  assert.equal(pickOption(opts, 'BANANA'), opts[1]);
});

test('pickOption: an exact match on the value beats a label prefix', () => {
  const opts = [
    { label: 'Apple', value: 'fruit-1' },
    { label: 'Avocado', value: 'a' },
  ];
  assert.equal(pickOption(opts, 'A'), opts[1]);
});

test('pickOption: then a label prefix, before a value prefix', () => {
  const opts = [
    { label: 'Lime', value: 'kiwi-green' },
    { label: 'Kiwi', value: 'k1' },
  ];
  assert.equal(pickOption(opts, 'ki'), opts[1]);
});

test('pickOption: then a value prefix', () => {
  const opts = [
    { label: 'Lime', value: 'kiwi-green' },
    { label: 'Kiwi', value: 'k1' },
  ];
  assert.equal(pickOption(opts, 'KIWI-G'), opts[0]);
});

test('pickOption: nothing matching, or nothing typed, gives null', () => {
  const opts = [{ label: 'Apple', value: 'a' }];
  assert.equal(pickOption(opts, 'Mango'), null);
  assert.equal(pickOption(opts, ''), null);
  assert.equal(pickOption([], 'Apple'), null);
});

// --- pickFile ----------------------------------------------------------------

test('pickFile: an exact match wins over a case-insensitive one', () => {
  assert.equal(pickFile(['a.zip', 'A.zip'], 'A.zip'), 'A.zip');
  assert.equal(pickFile(['a.zip', 'A.zip'], 'a.zip'), 'a.zip');
});

test('pickFile: else the only name equal to the text ignoring case', () => {
  assert.equal(pickFile(['Photo.JPG', 'a.zip'], 'photo.jpg'), 'Photo.JPG');
});

test('pickFile: two names equal to the text ignoring case are ambiguous', () => {
  assert.equal(pickFile(['A.zip', 'a.zip'], 'A.ZIP'), null);
});

test('pickFile: else the only name containing the text, ignoring case', () => {
  assert.equal(pickFile(['Photo.JPG', 'a.zip'], 'photo'), 'Photo.JPG');
  assert.equal(pickFile(['Photo.JPG', 'a.zip'], 'zip'), 'a.zip');
});

test('pickFile: a text that several names contain is ambiguous', () => {
  const names = ['report-2024.pdf', 'report-2025.pdf'];
  assert.equal(pickFile(names, 'report'), null);
  assert.equal(pickFile(names, '2025'), 'report-2025.pdf');
});

test('pickFile: an exact match beats a name that also contains the text', () => {
  assert.equal(pickFile(['a.zip', 'a.zip.bak'], 'a.zip'), 'a.zip');
});

test('pickFile: a case-insensitive equal name beats a name that contains the text', () => {
  assert.equal(pickFile(['Notes.txt', 'old notes.txt'], 'notes.txt'), 'Notes.txt');
});

test('pickFile: the text is trimmed', () => {
  assert.equal(pickFile(['a.zip'], '  a.zip '), 'a.zip');
});

test('pickFile: no text, or no files, gives null', () => {
  for (const t of ['', '   ', null, undefined]) assert.equal(pickFile(['a.zip'], t), null, `text ${JSON.stringify(t)}`);
  assert.equal(pickFile([], 'a'), null);
});

test('pickFile: nothing matching gives null, never the text', () => {
  assert.equal(pickFile(['Photo.JPG', 'a.zip'], 'kiwi'), null);
});

test('pickFile: Polish letters lower-case too', () => {
  assert.equal(pickFile(['Książka.pdf'], 'książka'), 'Książka.pdf');
});

test('pickFile: an NFD name (as macOS may hand it back) matches NFC text, and the original is returned', () => {
  const nfd = 'Książka.pdf'.normalize('NFD');
  const nfc = 'Książka.pdf'.normalize('NFC');
  assert.notEqual(nfd, nfc);
  const got = pickFile([nfd], nfc);
  assert.equal(got, nfd);
  assert.equal(pickFile([nfd], 'książka'.normalize('NFC')), nfd);
});

// --- safeFileName --------------------------------------------------------------

test('safeFileName keeps a plain name', () => {
  assert.equal(safeFileName('report.pdf'), 'report.pdf');
});

test('safeFileName keeps only the base name, with / and \\ as separators', () => {
  assert.equal(safeFileName('../../etc/passwd'), 'passwd');
  assert.equal(safeFileName('a\\b.pdf'), 'b.pdf');
});

test('safeFileName removes control characters', () => {
  assert.equal(safeFileName('a\nb\t.pdf'), 'ab.pdf');
});

test('safeFileName strips leading dots', () => {
  assert.equal(safeFileName('.hidden'), 'hidden');
});

test('safeFileName strips leading dots behind leading spaces too', () => {
  assert.equal(safeFileName(' .hidden'), 'hidden');
  assert.equal(safeFileName(' ..'), 'download');
  assert.equal(safeFileName(' .'), 'download');
  assert.equal(safeFileName('a/ ..'), 'download');
});

test('safeFileName: nothing usable left gives "download"', () => {
  for (const s of ['', null, undefined, '.', '..', '///']) {
    assert.equal(safeFileName(s), 'download', `input ${JSON.stringify(s)}`);
  }
});

test('safeFileName cuts a long name to 200 characters and keeps the extension', () => {
  const got = safeFileName('x'.repeat(300) + '.pdf');
  assert.ok(got.length <= 200, `length ${got.length}`);
  assert.ok(got.endsWith('.pdf'), got);
  assert.ok(got.startsWith('x'), got);
});

// --- uniqueName ------------------------------------------------------------------

test('uniqueName: a free name stays as it is', () => {
  assert.equal(uniqueName('a.pdf', []), 'a.pdf');
  assert.equal(uniqueName('a.pdf', ['a (1).pdf']), 'a.pdf');
});

test('uniqueName: a taken name gets the lowest free number before the extension', () => {
  assert.equal(uniqueName('a.pdf', ['a.pdf']), 'a (1).pdf');
  assert.equal(uniqueName('a.pdf', ['a.pdf', 'a (1).pdf']), 'a (2).pdf');
});

test('uniqueName: taken is any iterable', () => {
  assert.equal(uniqueName('a.pdf', new Set(['a.pdf', 'a (1).pdf'])), 'a (2).pdf');
});

test('uniqueName compares ignoring case', () => {
  assert.equal(uniqueName('a.pdf', ['A.PDF']), 'a (1).pdf');
  assert.equal(uniqueName('a.pdf', ['A.PDF', 'A (1).PDF']), 'a (2).pdf');
});

test('uniqueName compares NFC-normalized', () => {
  assert.equal(uniqueName('Książka.pdf'.normalize('NFC'), ['Książka.pdf'.normalize('NFD')]), 'Książka (1).pdf'.normalize('NFC'));
});

test('uniqueName: a name with no extension gets the number at the end', () => {
  assert.equal(uniqueName('README', ['README']), 'README (1)');
});

test('uniqueName splits off the last extension only', () => {
  assert.equal(uniqueName('archive.tar.gz', ['archive.tar.gz']), 'archive.tar (1).gz');
});

// --- formatBytes ---------------------------------------------------------------------

test('formatBytes: bytes below 1024', () => {
  assert.equal(formatBytes(0), '0 B');
  assert.equal(formatBytes(1), '1 B');
  assert.equal(formatBytes(1023), '1023 B');
});

test('formatBytes: kB, rounded to a whole number', () => {
  assert.equal(formatBytes(1024), '1 kB');
  assert.equal(formatBytes(1536), '2 kB');
  assert.equal(formatBytes(5000), '5 kB');
});

test('formatBytes: a kB count that rounds to 1024 is shown in MB', () => {
  assert.equal(formatBytes(1048575), '1.0 MB');
});

test('formatBytes: MB and GB with one decimal', () => {
  assert.equal(formatBytes(1048576), '1.0 MB');
  assert.equal(formatBytes(1258291), '1.2 MB');
  assert.equal(formatBytes(5 * 1024 ** 3), '5.0 GB');
});

test('formatBytes: a negative number, NaN, a string or nothing gives null', () => {
  for (const n of [-1, NaN, '12', undefined]) assert.equal(formatBytes(n), null, `input ${String(n)}`);
});

// --- pngSize -----------------------------------------------------------------

// A PNG starts with an 8-byte signature and an IHDR chunk: length (13),
// "IHDR", width and height as big-endian 32-bit integers, then bit depth,
// colour type, compression, filter, interlace and the chunk's CRC.
function pngHeader(width, height) {
  const b = Buffer.alloc(8 + 4 + 4 + 13 + 4);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b, 0);
  b.writeUInt32BE(13, 8);
  b.write('IHDR', 12, 'ascii');
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  b[24] = 8; // bit depth
  b[25] = 6; // RGBA
  return b;
}

test('pngSize reads width and height from the IHDR', () => {
  assert.deepEqual(pngSize(pngHeader(540, 1100)), { width: 540, height: 1100 });
  assert.deepEqual(pngSize(pngHeader(1280, 720)), { width: 1280, height: 720 });
});

test('pngSize of something that is not a PNG is null', () => {
  assert.equal(pngSize(Buffer.from('not-really-a-png')), null);
  assert.equal(pngSize(Buffer.alloc(0)), null);
});

// --- pickerExample (runs in the page; local clock) -------------------------------

test('pickerExample writes the local today in each input type\'s own format', () => {
  const now = new Date(2031, 3, 9, 8, 5).getTime(); // 9 April 2031, 08:05 local
  assert.equal(pickerExample({ type: 'date', now }), '2031-04-09');
  assert.equal(pickerExample({ type: 'time', now }), '08:05');
  assert.equal(pickerExample({ type: 'datetime-local', now }), '2031-04-09T08:05');
  assert.equal(pickerExample({ type: 'month', now }), '2031-04');
  assert.equal(pickerExample({ type: 'week', now }), '2031-W15');
  assert.equal(pickerExample({ type: 'color', now }), '#336699');
  assert.equal(pickerExample({ type: 'text', now }), null);
});

test('pickerExample: the ISO week of a year\'s edges belongs to the year of its Thursday', () => {
  assert.equal(pickerExample({ type: 'week', now: new Date(2027, 0, 1, 12).getTime() }), '2026-W53'); // Friday
  assert.equal(pickerExample({ type: 'week', now: new Date(2024, 11, 30, 12).getTime() }), '2025-W01'); // Monday
  assert.equal(pickerExample({ type: 'week', now: new Date(2026, 10, 22, 12).getTime() }), '2026-W47'); // Sunday
});
