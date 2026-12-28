// node wasm/test/browser.mjs <app>      what only a real page can test: picking, typing, pasting
import path from 'node:path'; import { open, check, out } from './page.mjs';
const TESTS = {
  explorer: async ({ at, M, K, page, pause, picture, failed }) => {
    const before = await picture(); let shown = 0;
    for (let x = 0.12; x < 0.7; x += 0.02) for (let y = 0.4; y < 0.85; y += 0.05) { await M.move(...at(x, y)); await pause(5); }
    await pause(200); shown = await page.evaluate('[...document.querySelectorAll("#plot")].length');
    check('moving over the points', !await failed(), await failed());
    await M.click(...at(0.65, 0.045)); await K.type('body mass > 4000'); await K.press('Enter'); await pause(300); await page.screenshot({ path: path.join(out, 'explorer-filter.png') });
    check('typed a filter', await picture() !== before && !await failed(), await failed());
    await M.click(...at(0.65, 0.045)); await K.press('ControlOrMeta+a'); await page.evaluate(() => navigator.clipboard.writeText('bill depth < 17')); await K.press('ControlOrMeta+v'); await K.press('Enter'); await pause(300);
    check('pasted a filter', !await failed(), await failed()); await page.screenshot({ path: path.join(out, 'explorer-paste.png') });
  },
};
const app = process.argv[2];
const { page, failed, close, pause } = await open(`dist/${app}`, 860, 1300), M = page.mouse, K = page.keyboard;
const box = await page.locator('#plot').boundingBox(), at = (x, y) => [box.x + x * box.width, box.y + y * box.height];
const picture = () => page.evaluate('document.getElementById("plot").toDataURL()');
await page.locator('#plot').screenshot({ path: path.join(out, `${app}-start.png`) }); check(`${app} starts`, !await failed(), await failed());
await TESTS[app]?.({ page, failed, pause, M, K, at, picture });
await close();
