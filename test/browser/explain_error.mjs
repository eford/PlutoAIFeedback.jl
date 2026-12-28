// Clicks the error explainer's button in a real browser. Not run by Pkg.test (it needs Playwright).
//   1. julia --project=<environment with Pluto and this package> explain_error_server.jl 2345
//   2. In a folder with `npm i playwright`:  node explain_error.mjs "<the printed URL, with ?secret=...>" [no-state]
//      (set CHROMIUM to the path of a browser if Playwright has not downloaded its own)
// `no-state` hides window.editor_state (undocumented in Pluto), so the button has to read the page instead.
import { chromium } from 'playwright';
const base = process.argv[2];
const noState = process.argv[3] === 'no-state';
const cell = (i) => `pluto-cell[id="10000000-0000-0000-0000-00000000000${i}"]`;
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
const page = await (await browser.newContext()).newPage();
const results = [];
const check = (name, ok, extra = '') => { results.push(ok); console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok || !extra ? '' : '  ' + extra)); };

if (noState) await page.addInitScript(() => Object.defineProperty(window, 'editor_state', { get: () => undefined, set: () => {} }));
await page.goto(base, { waitUntil: 'load' });
if (!page.url().includes('edit')) await page.locator('a[href*="edit?id="]').first().click();
const button = page.locator('bond[def="ai_err"]').getByRole('button', { name: 'Explain my error' });
await button.waitFor({ timeout: 180000 });
await page.waitForSelector(`${cell(5)}.errored:not(.running):not(.queued)`, { timeout: 180000 });
await page.waitForTimeout(2000);
check('button has an accessible name', await button.count() === 1);
const box = await button.boundingBox();
check('button is at least 24px high', box.height >= 24, String(box.height));
check('nothing is explained before a click', !/Explaining/.test(await page.locator(cell(7)).innerText()));

await button.focus();
const working = page.locator('bond[def="ai_err"] .paif-working');
await page.keyboard.press('Enter');
check('"Working…" shows at once, in a live region', (await working.innerText()) === 'Working…' && (await working.getAttribute('role')) === 'status');
await page.waitForFunction((s) => /MOCK EXPLANATION/.test(document.querySelector(s)?.innerText ?? ''), cell(7), { timeout: 60000 });
const shown = await page.locator(`${cell(7)} pluto-output`).innerText();
check('keyboard click gets an explanation', /MOCK EXPLANATION/.test(shown));
check('"Working…" is gone once there is a result', (await working.innerText()) === '');
check('it explains the cell where the error started', /started in an earlier cell/.test(shown) && /total = begin/.test(shown), shown);
check('the result is a live region', await page.locator(`${cell(7)} .paif-result[role="status"]`).count() === 1);
check('the link points at that cell', await page.locator(`${cell(7)} .paif-result a`).getAttribute('href') === '#10000000-0000-0000-0000-000000000004');

const sent = await page.locator(`${cell(8)} pluto-output`).innerText();
check('the whole cell is sent, also the part the editor has not drawn', /LAST LINE/.test(sent));
check('the error is sent', /MethodError/.test(sent), sent.slice(-1500));
check('the upstream cell is sent', /xs = \["1", "2"\]/.test(sent));
check('types are sent', /xs: Vector\{String\}, size \(2,\)/.test(sent), sent.slice(-600));
if (!noState) check('the stack trace is sent', /Stacktrace/.test(sent));

await button.click();
await page.waitForTimeout(1500);
check('the same error again is answered from memory', /MOCK EXPLANATION/.test(await page.locator(cell(7)).innerText()));
// editing and re-running the explained cell: the same error keeps the explanation, another error or none replaces it
const rerun = async (code) => {
  await page.evaluate(([s, c]) => document.querySelector(s).querySelector('.cm-editor').CodeMirror.setValue(c), [cell(4), code]);
  await page.waitForTimeout(300);
  await page.locator(`${cell(4)} .cm-content`).focus();
  await page.keyboard.press('Shift+Enter');
  await page.waitForTimeout(3000);
};
const explained = page.locator(`${cell(7)} .paif-explained`);
const outdated = page.locator(`${cell(7)} .paif-outdated`);
await rerun('total = sum(xs) + 1 # edited');
check('the same error again keeps the explanation', await explained.isVisible() && (await outdated.innerText()) === '', await outdated.innerText());
await rerun('total = undefined_name');
if (!noState) check('a different error replaces the explanation', !(await explained.isVisible()) && /different error/.test(await outdated.innerText()), await outdated.innerText());
await rerun('total = 3');
check('fixing the error replaces the explanation', !(await explained.isVisible()) && /no longer has an error/.test(await outdated.innerText()), await outdated.innerText());
await browser.close();
console.log(`${results.filter(Boolean).length}/${results.length} passed`);
process.exit(results.every(Boolean) ? 0 : 1);
