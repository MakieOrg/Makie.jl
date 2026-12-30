// node wasm/test/single.mjs <file.html> [picture.png]      opens the single-file version of an app from disk
import path from 'node:path'; import { createRequire } from 'node:module';
let chromium; try { ({ chromium } = await import('playwright')); } catch { ({ chromium } = createRequire((process.env.NODE_PATH || '.') + '/')('playwright')); }
const [file, picture] = process.argv.slice(2), browser = await chromium.launch({ channel: 'chrome' }).catch(() => chromium.launch()), page = await browser.newPage(), requests = [];
page.on('request', request => { if (/^(https?|file):/.test(request.url())) requests.push(request.url()); });
await page.goto('file://' + path.resolve(file)); await page.waitForFunction('window.ready || window.failed', null, { timeout: 50000 });
await page.waitForTimeout(300); if (picture) await page.screenshot({ path: picture });
const failure = await page.evaluate('window.failed ?? window.problems.map(p => p.text).join()');
console.log(failure || requests.length !== 1 ? 'FAIL' : 'ok  ', await page.textContent('#status'), failure, `${requests.length} requests`);
await browser.close();
