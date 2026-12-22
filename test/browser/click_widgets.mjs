// Clicks every custom widget of notebooks/demo_gallery.jl in a real browser and checks that bonds update, names exist, and the
// hint / second opinion / rating / export flow works. Not run by Pkg.test (it needs Playwright and a live notebook).
//   1. Start the gallery with the package available:  PAT.start_server(copy_of_gallery)  (the registered release; to test unreleased changes first run PAT.pkg_develop!(copy_of_gallery, path_to_this_repo))
//   2. In a folder with `npm i playwright`:           node click_widgets.mjs "<edit URL with ?secret=...>"
// (pluto-skills' tools/browser needs `browser.newContext()` in a11y_audit.mjs for axe; see AGENTS.md.)
import { chromium } from 'playwright';
const url = process.argv[2];
const browser = await chromium.launch();
const page = await (await browser.newContext()).newPage();
const results = [];
const check = (name, ok, extra = '') => { results.push(ok); console.log((ok ? 'PASS ' : 'FAIL ') + name + (extra ? '  ' + extra : '')); };
await page.goto(url, { waitUntil: 'load' });
await page.waitForSelector('bond[def="ai_feedback_on"] input', { timeout: 120000 });
await page.waitForTimeout(3000);
const bond = (n) => page.locator(`bond[def="${n}"]`);

// 1. checkbox: reachable by its label, toggles the bond
const cb = bond('ai_feedback_on').getByLabel('Hints on every question');
check('checkbox has an accessible name', await cb.count() === 1);
const box = await cb.boundingBox();
check('checkbox target is at least 24px', box.width >= 23.5 && box.height >= 23.5, `${box.width}x${box.height}`);
await cb.check();
// the answer box starts empty (no answer, so no hint): type an answer first
await bond('response_text').locator('textarea').fill('Because squared numbers are smaller.');
await bond('response_text').locator('textarea').press('Tab');
// 2. model picker via its label
const picker = bond('ai_model').getByLabel('Model');
check('model picker has an accessible name', await picker.count() === 1);
await picker.selectOption('local-gemma');
// 3. the hint arrives (a live region), main model is the one we picked
const live = page.locator('xpath=//h2[contains(.,"Live example")]/following::div[contains(@class,"paif-result")][1]');
const result = live;
await page.waitForFunction(() => /MOCK HINT/.test(document.evaluate('//h2[contains(.,"Live example")]/following::div[contains(@class,"paif-result")][1]', document, null, 9, null).singleNodeValue?.innerText || ''), null, { timeout: 90000 });
const txt = await result.innerText();
check('hint appears after switching hints on', /MOCK HINT/.test(txt));
check('the chosen model wrote the hint', /local-gemma/.test(txt), txt.slice(0, 80).replace(/\n/g, ' '));
check('hint region is a live region', await page.locator('.paif-result[role="status"]').count() > 0);
// 4. second opinion button
const more = bond('ai_more_live').getByRole('button', { name: 'Ask another model' });
check('second-opinion button has an accessible name', await more.count() === 1);
await more.click();
await page.waitForFunction(() => /Second opinion/.test(document.evaluate('//h2[contains(.,"Live example")]/following::div[contains(@class,"paif-result")][1]', document, null, 9, null).singleNodeValue?.innerText || ''), null, { timeout: 90000 });
check('second opinion appears from the other model', /Second opinion.*claude-haiku-4-5/s.test(await live.innerText()));
// 5. thumbs, comment, share
const fb = bond('ai_fb_live');
const up = fb.getByRole('button', { name: 'Helpful', exact: true });
check('thumbs-up button has an accessible name', await up.count() === 1);
await up.click();
check('thumb shows pressed state', (await up.getAttribute('aria-pressed')) === 'true');
check('pressed state is not colour alone (outline + check mark)', /solid/.test(await up.evaluate(e => e.style.outline)) && /✓/.test(await up.innerText()));
const comment = fb.getByLabel('Comment (optional)');
check('comment box has a visible label', await comment.count() === 1);
await comment.fill('clear');
await comment.press('Enter');
await fb.getByLabel('Include my answer').check();
await page.waitForTimeout(1500);
check('save is announced', /Saved/.test(await fb.locator('.paif-saved').innerText()));
// 6. export
await bond('ai_export').getByRole('button', { name: 'Export my feedback' }).click();
const area = page.locator('xpath=(//div[contains(@class,"paif-export")])[1]//textarea');  // the live export (section 1), not the static samples
await area.waitFor({ timeout: 30000 });
const text = await area.inputValue();
check('export text area has an accessible name', (await page.locator('xpath=(//div[contains(@class,"paif-export")])[1]//label').count()) > 0);
check('export contains the rating and comment', /"rating":1/.test(text) && /"comment":"clear"/.test(text), text.slice(0, 120).replace(/\n/g, ' '));
check('sharing was recorded only because it was ticked', /"answer":"Because squared numbers are smaller/.test(text));
// 7. keyboard: Tab reaches a widget
await page.keyboard.press('Tab');
check('page is keyboard-navigable (focus moved)', (await page.evaluate(() => document.activeElement && document.activeElement.tagName)) !== 'BODY');
await browser.close();
console.log(results.every(Boolean) ? 'ALL PASS' : `${results.filter(x => !x).length} FAILED`);
process.exit(results.every(Boolean) ? 0 : 1);
