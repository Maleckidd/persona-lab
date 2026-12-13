async (page) => {
  const A = __ACTION__;
  const SHOT = __SHOT__;
  const CLIP = __CLIP__;
  const fb = [], k = page.keyboard, wait = (ms) => page.waitForTimeout(ms);
  const sel = () => page.evaluate(() => { const e = document.activeElement; return e && e.tagName === 'SELECT' ? [...e.options].map((o) => o.text) : null; });
  const t = A.type, tabs = new Set(page.context().pages());
  if (t === 'tap') await page.mouse.click(A.x, A.y);
  else if (t === 'type') await k.type(String(A.text), { delay: 20 });
  else if (t === 'paste') CLIP ? await k.insertText(CLIP) : fb.push('Nothing was pasted: your clipboard is empty.');
  else if (t === 'scroll') await page.mouse.wheel(0, A.direction === 'up' ? -500 : 500);
  else if (t === 'back') (await page.goBack().catch(() => null)) || fb.push('Back did nothing.');
  else if (t === 'enter') await k.press('Enter');
  else if (t === 'wait') await wait(2000);
  else if (t === 'choose') {
    const o = await sel();
    if (!o) fb.push('There is no list of choices open.');
    else if (!o.includes(String(A.option))) fb.push('There is no choice "' + A.option + '" in the list.');
    else await page.evaluate((l) => { const e = document.activeElement; e.value = [...e.options].find((x) => x.text === l).value;
      ['input', 'change'].forEach((n) => e.dispatchEvent(new Event(n, { bubbles: true }))); e.blur(); }, String(A.option));
  } else fb.push(t === 'dialog' ? 'There is no box to answer.' : 'That action is not available.');
  await wait(800);
  const opened = page.context().pages().filter((p) => !tabs.has(p));
  if (opened.length) {
    const p = opened[opened.length - 1];
    await p.waitForLoadState('domcontentloaded', { timeout: 5000 }).catch(() => {});
    const url = p.url();
    for (const q of opened) await q.close().catch(() => {});
    if (url && url !== 'about:blank') { await page.goto(url).catch(() => {}); fb.push('That opened a new tab, shown now; back returns to where you were.'); }
  }
  const o = t === 'tap' ? await sel() : null;
  if (o) fb.push('A list of choices is open: ' + o.map((x) => '"' + x + '"').join(', ') + '. Answer with {"type": "choose", "option": "..."}, or tap elsewhere to close it.');
  await page.screenshot({ path: SHOT });
  return fb.join('\n');
}
