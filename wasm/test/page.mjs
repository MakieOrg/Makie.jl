// Serves a folder below wasm and opens it in Chromium, for the tests of single apps.
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
let chromium; try { ({ chromium } = await import('playwright')); } catch { ({ chromium } = createRequire((process.env.NODE_PATH || '.') + '/')('playwright')); }
export const here = import.meta.dirname, out = path.join(here, 'out'); fs.mkdirSync(out, { recursive: true });
const types = { '.html': 'text/html', '.mjs': 'text/javascript', '.json': 'application/json' };
let bad = 0;
export const check = (name, ok, detail = '') => { if (!ok) bad++; console.log(ok ? 'ok  ' : 'FAIL', name, detail); };
export async function open(folder, height = 760, width = 1040, prepare = () => {}) {
  const root = path.join(here, '..', folder);
  const srv = http.createServer((q, r) => { const p = path.join(root, q.url === '/' ? 'index.html' : q.url.split('?')[0]); if (!fs.existsSync(p)) { r.writeHead(404); return r.end(); } r.writeHead(200, { 'content-type': types[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(r); });
  await new Promise(r => srv.listen(0, r));
  const b = await chromium.launch(), page = await b.newPage({ viewport: { width, height }, permissions: ['clipboard-read', 'clipboard-write'] });
  page.on('pageerror', e => check('page error', false, String(e).slice(0, 500)));
  await prepare(page);
  await page.goto(`http://127.0.0.1:${srv.address().port}/`); await page.waitForFunction('window.ready||window.failed', null, { timeout: 120000 });
  console.log(await page.textContent('#status'));
  const failed = () => page.evaluate('window.failed || (window.problems ?? []).map(p => `${p.where}: ${p.text} ${p.details}`).join("\\n")');
  const close = async () => {
    const t = (await page.evaluate('window.frameTimes')).sort((a, b) => a - b); console.log('     frame ms: median', t[t.length >> 1].toFixed(1), 'max', t.at(-1).toFixed(0));
    if (bad) console.log(await failed(), await page.evaluate('(window.allLog?.() ?? "").slice(-3000)'));
    await b.close(); srv.close(); process.exit(bad ? 1 : 0);
  };
  return { page, failed, close, pause: ms => page.waitForTimeout(ms) };
}
