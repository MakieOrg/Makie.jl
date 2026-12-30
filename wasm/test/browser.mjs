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
  patterns: async ({ at, M, page, pause, picture, failed }) => {
    const shot = name => page.screenshot({ path: path.join(out, `patterns-${name}.png`) });
    const changes = async (name, act) => { const before = await picture(); await act(); await pause(400); await shot(name.replaceAll(' ', '-')); check(name, await picture() !== before && !await failed(), await failed()); };
    const drag = async (from, to) => { await M.move(...at(...from)); await M.down(); await M.move(...at(...to), { steps: 8 }); await M.up(); };
    const click = (x, y) => () => M.click(...at(x, y));
    await pause(1000); await changes('grows', () => {});
    await changes('paused', click(0.77, 0.05)); const still = await picture(); await pause(300); check('stands still', await picture() === still);
    await changes('painted', () => drag([0.5, 0.5], [0.7, 0.6]));
    await changes('chose a preset', click(0.12, 0.44));
    await changes('scrolled the presets', async () => { await M.move(...at(0.12, 0.5)); await M.wheel(0, 300); });
    await changes('opened the surface', click(0.335, 0.124));
    await changes('turned the surface', () => drag([0.6, 0.6], [0.7, 0.62]));
    await changes('opened the map', click(0.392, 0.124));
    await changes('chose in the map', click(0.6, 0.45));
    await changes('opened the chart', click(0.453, 0.124));
    await changes('opened the settings', click(0.949, 0.05));
    await changes('moved a slider', () => drag([0.45, 0.43], [0.55, 0.43]));
    await changes('closed the settings', click(0.69, 0.35));
    await changes('back to the pattern', click(0.271, 0.124));
  },
  orbitals: async ({ at, M, page, pause, picture, failed }) => {
    const changes = async (name, act) => { const before = await picture(); await act(); await pause(500); check(name, await picture() !== before && !await failed(), await failed()); };
    const choose = (x, option) => async () => { await M.click(...at(x, 0.04)); await pause(300); await M.click(...at(x, 0.04 + 0.05 * option)); };
    await changes('turned the 3D axis', async () => { await M.move(...at(0.24, 0.45)); await M.down(); await M.move(...at(0.3, 0.42), { steps: 5 }); await M.up(); });
    await changes('dragged in a slice', async () => { await M.move(...at(0.6, 0.25)); await M.down(); await M.move(...at(0.64, 0.2), { steps: 5 }); await M.up(); });
    await changes('chose the cloud', choose(0.7, 2));
    await changes('chose the slices', choose(0.7, 3)); await page.screenshot({ path: path.join(out, 'orbitals-slices.png') });
    await changes('chose the contours', choose(0.7, 1));
    await changes('chose another state', choose(0.26, 2));
    await M.click(...at(0.8, 0.04)); await pause(1500);
    await changes('plays', () => {}); await M.click(...at(0.8, 0.04)); await pause(300); await page.screenshot({ path: path.join(out, 'orbitals-end.png') });
  },
};
const app = process.argv[2];
const { page, failed, close, pause } = await open(`dist/${app}`, 860, 1300), M = page.mouse, K = page.keyboard;
const box = await page.locator('#plot').boundingBox(), at = (x, y) => [box.x + x * box.width, box.y + y * box.height];
const picture = () => page.evaluate('document.getElementById("plot").toDataURL()');
await page.locator('#plot').screenshot({ path: path.join(out, `${app}-start.png`) }); check(`${app} starts`, !await failed(), await failed());
await TESTS[app]?.({ page, failed, pause, M, K, at, picture });
await close();
