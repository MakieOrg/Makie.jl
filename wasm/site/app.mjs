import { instantiate, FileSystem } from './whisk.mjs';
import { prepare } from './renderer.mjs';
import { listen } from './input.mjs';

const canvas = document.getElementById('plot'), status = document.getElementById('status'), problem = document.getElementById('problem');
// 64-bit WebAssembly memory: Chrome / Edge 133+, Firefox 134+, not Safari
const memory64 = WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 5, 3, 1, 4, 1]));
const IDLE_TICKS = 8, TICK = 100;      // Makie finishes some interactions a moment after the last event

const decoded = text => Uint8Array.fromBase64?.(text) ?? Uint8Array.from(atob(text), c => c.charCodeAt(0));
const fetched = async url => {
  const embedded = document.getElementById(url);               // a page that is a single file contains them (single.jl)
  if (embedded) return new Response(decoded(embedded.textContent));
  const response = await fetch(url); if (!response.ok) throw new Error(`${url}: ${response.status}`); return response;
};
const bytesOf = async response => new Uint8Array(await response.arrayBuffer());

async function start() {
  if (!memory64) throw new Error('This browser does not support 64-bit WebAssembly (memory64) yet. Current versions of Chrome, Edge and Firefox do.');
  const t0 = performance.now(), files = new FileSystem(), { fonts } = await (await fetched('build.json')).json();
  status.textContent = 'Loading …';
  const loaded = Object.entries(fonts).map(async ([name, path]) => files.writeFile(path, await bytesOf(await fetched(name))));       // where the app expects them
  const [wasm] = await Promise.all([fetched('main.wasm.gz').then(r => bytesOf(new Response(r.body.pipeThrough(new DecompressionStream('gzip'))))), ...loaded]);
  const t1 = performance.now(), log = [];
  const picking = {}, functions = {
    pick_sorted(...a) { return picking.pick_sorted.apply(this, a); }, pick_closest(...a) { return picking.pick_closest.apply(this, a); }, pick_area(...a) { return picking.pick_area.apply(this, a); },
    copy(address, length) { navigator.clipboard?.writeText(this.text(address, length)); return 0; },
  };
  const julia = await instantiate(wasm, { files, functions, output: (fd, text) => { log.push(text); } }), t2 = performance.now();
  // Calls that can suspend, so that Julia's tasks (@async, sleep, Timer) run. Without them the script works, but no tasks.
  const calls = julia.async ?? julia.exports, bytes = (pointer, length) => new Uint8Array(julia.memory.buffer, Number(pointer), Number(length)).slice();

  // An error stays with the callback or plot it happened in: tell, and go on.
  window.problems = [];
  let known = 0;
  const report = where => {
    const text = new TextDecoder().decode(bytes(julia.exports.app_error(), julia.exports.app_error_length()));
    if (text) tell(where, text);
  };
  const reportTasks = () => {                                   // what `errormonitor` prints when a task fails
    const failure = log.slice(known).join('').match(/unhandled task error: (.*)/i);
    if (failure) tell('a task', failure[1]);
  };
  const tell = (where, text) => {
    const details = log.slice(known).join('').trim(); known = log.length;
    window.problems.push({ where, text, details }); console.error(`Julia (${where}): ${text}\n${details}`);
    if (problem) { problem.hidden = false; problem.querySelector('summary').textContent = `Something in the app failed (${window.problems.length}): ${text}`; problem.querySelector('pre').textContent = window.problems.slice(-5).map(p => `${p.where}: ${p.text}\n${p.details}`).join('\n\n').slice(-6000); }
  };
  let W = 1, H = 1;
  if (await calls.app_init() !== 0) { report('start'); throw new Error(window.problems[0].text); }
  [W, H] = [Number(julia.exports.app_width()), Number(julia.exports.app_height())];
  const page = prepare(canvas, W, H); Object.assign(picking, page.picking);
  const draw = () => { const pointer = julia.exports.app_draw(); const changed = page.paint(window.lastFrame = bytes(pointer, julia.exports.app_length())); report('drawing'); reportTasks(); return changed; };
  draw(); known = log.length;
  const t3 = performance.now(); window.timings = { load: t1 - t0, runtime: t2 - t1, figure: t3 - t2 };
  status.textContent = `Ready: Julia started in ${Math.round(t2 - t1)} ms, the figure took ${Math.round(t3 - t2)} ms.`;

  // Julia takes one call at a time, so input that arrives during a frame waits for the next.
  let queue = [], pending = false, running = false, alarm, lastTick = performance.now(); window.frameTimes = [];
  const request = () => { if (!pending) { pending = true; requestAnimationFrame(frame); } };
  const frame = async () => {
    if (running) return;
    running = true; clearTimeout(alarm);
    const now = performance.now(), calling = queue; queue = []; let changed;
    const elapsed = (now - lastTick) / 1000; lastTick = now;
    try {
      for (const [name, ...parameters] of [['app_tick', elapsed], ...calling]) if (await calls[name](...parameters) !== 0) report(name);
      changed = draw();
    } catch (error) { fail(error); return; }                    // the module itself stopped, or the page's code has an error
    window.frameTimes.push(performance.now() - now); running = pending = false;
    if (queue.length || changed || julia.exports.app_ticks()) request();       // an animation goes on as long as it changes something
    const wake = Number(julia.exports.app_next_wake());
    if (wake >= 0) alarm = setTimeout(frame, wake);             // when the next sleeping task or timer is due
  };
  let clock;
  const idle = left => { clearTimeout(clock); if (left > 0) clock = setTimeout(() => { request(); idle(left - 1); }, TICK); };
  const isMove = call => call?.[0] === 'app_mouse' && call[1] === 0n;
  const send = (...call) => { if (isMove(call) && isMove(queue.at(-1))) queue.pop(); queue.push(call); request(); idle(IDLE_TICKS); };
  listen(canvas, () => [W, H], send); request();

  if (canvas.dataset.fill !== undefined) {                      // <canvas data-fill>: the figure follows the size of the element around it
    const around = canvas.parentElement;
    if (getComputedStyle(around).position === 'static') around.style.position = 'relative';
    Object.assign(canvas.style, { position: 'absolute', inset: 0, width: '100%', height: '100%' });      // out of the flow, or canvas and element would enlarge each other
    new ResizeObserver(([entry]) => {
      const { width, height } = entry.contentRect; if (width < 50 || height < 50) return;
      [W, H] = [Math.round(width), Math.round(height)]; send('app_resize', BigInt(W), BigInt(H)); page.resize(W, H);
    }).observe(around);
  }
  window.sendToJulia = message => { julia.post(message); request(); };      // for other scripts of the page: WhiskHost.messages() receives it
  window.allLog = () => log.join('');
  dispatchEvent(new Event('julia-ready')); window.ready = true;
}
function fail(error) { status.textContent = `The app stopped: ${error}. Reload the page to start it again.`; console.error(error); window.failed = String(error?.stack ?? error); }
start().catch(fail);
