// node wasm/test/replay.mjs <app> <seed>      after replay.jl: makes the same calls in wasm/dist/<app> and compares what is drawn
import fs from 'node:fs'; import path from 'node:path'; import zlib from 'node:zlib';
const [app, seed] = process.argv.slice(2), here = import.meta.dirname, dist = path.join(here, '..', 'dist', app), files = path.join(here, 'out', 'replay');
const { instantiate, FileSystem } = await import(path.join(dist, 'whisk.mjs')), { messages, observables } = await import(path.join(dist, 'messages.mjs'));
const TOLERANCE = 2e-3, RUNS_TASKS = ['animation', 'report'].includes(app);      // tasks follow the real clock, not the recorded one
const calls = fs.readFileSync(path.join(files, `${app}-${seed}.jsonl`), 'utf8').trim().split('\n').map(line => JSON.parse(line)), pictures = fs.readFileSync(path.join(files, `${app}-${seed}.bin`));

const system = new FileSystem(), { fonts } = JSON.parse(fs.readFileSync(path.join(dist, 'build.json')));
for (const [name, target] of Object.entries(fonts)) system.writeFile(target, new Uint8Array(fs.readFileSync(path.join(dist, name))));
const log = [], none = () => 0;
const julia = await instantiate(new Uint8Array(zlib.gunzipSync(fs.readFileSync(path.join(dist, 'main.wasm.gz')))), { files: system, output: (_, text) => log.push(text), functions: { pick_sorted: none, pick_closest: function (address, length) { this.array(Uint32Array, address, length).fill(0); return 1; }, pick_area: function (address, length) { this.array(Uint32Array, address, length).fill(0); return length / 3; }, copy: none } });
const bytes = (pointer, length) => new Uint8Array(julia.memory.buffer, Number(pointer), Number(length)).slice();
const error = () => new TextDecoder().decode(bytes(julia.exports.app_error(), julia.exports.app_error_length()));

// the two runs name plots and observables differently: names have to correspond one to one
const partner = new Map(), isName = x => typeof x === 'string' && /^([a-z]+-)?\d{10,20}$/.test(x);
function difference(a, b, where = '') {
  if (isName(a) && isName(b)) { if (!partner.has(a) || where.startsWith('.inserted')) partner.set(a, b); return partner.get(a) === b ? null : `${where}: another object`; }
  if (typeof a === 'number' && typeof b === 'number') return a === b || Number.isNaN(a) && Number.isNaN(b) || Math.abs(a - b) <= TOLERANCE * Math.max(1, Math.abs(a)) ? null : `${where}: ${a} natively, ${b} here`;
  if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object') return a === b ? null : `${where}: ${String(a).slice(0, 60)} natively, ${String(b).slice(0, 60)} here`;
  if (a.callbacks && b.callbacks) return difference(a.id, b.id, `${where}.id`) ?? difference(a.value, b.value, where);
  const keys = Object.keys(a).sort(), other = Object.keys(b).sort();
  if (keys.length !== other.length || !ArrayBuffer.isView(a) && !Array.isArray(a) && keys.some((k, i) => k !== other[i])) return `${where}: ${keys.length} entries natively, ${other.length} here`;
  for (const k of keys) { const d = difference(a[k], b[k], `${where}.${k}`); if (d) return d; }
  return null;
}
// Whether Makie sends an unchanged empty array again depends on where its memory is.
const withoutEmpty = value => Array.isArray(value) ? value.filter(entry => !(Array.isArray(entry) && ArrayBuffer.isView(entry[1]) && !entry[1].length)) : value;
// The order in which observables and deletions arrive depends on object ids: compare the updates of every observable on its own.
function read(data) {
  observables.clear(); const all = [...messages(data)], updates = new Map();
  for (const [kind, id, value] of all) if (kind === 'update') updates.set(id, [...updates.get(id) ?? [], withoutEmpty(value)]);
  return { deleted: all.filter(m => m[0].startsWith('delete')).length, inserted: all.filter(m => m[0] !== 'update' && !m[0].startsWith('delete')), updates };
}
// Makie does not send a value that stayed the same. Whether one that changed in its last digit did differs between processors.
const SAME = 1e-5, sent = [new Map(), new Map()];
const isSame = (a, b) => typeof a === 'number' ? typeof b === 'number' && (Number.isNaN(a) && Number.isNaN(b) || Math.abs(a - b) <= SAME * Math.max(1, Math.abs(a))) : ArrayBuffer.isView(a) && ArrayBuffer.isView(b) && a.length === b.length && a.every((x, i) => isSame(x, b[i]));
const isEntry = entry => Array.isArray(entry) && entry.length === 2 && typeof entry[0] === 'string';
function withoutRepeated(values, id, side) {
  return values.map(value => !Array.isArray(value) || !value.every(isEntry) ? value : value.filter(([name, part]) => {
    const key = `${id}/${name}`, repeated = isSame(sent[side].get(key), part);
    if (!repeated) sent[side].set(key, part);
    return !repeated;
  })).filter(value => !Array.isArray(value) || value.length);
}
const changes = (updates, side) => new Map([...updates].map(([id, values]) => [id, withoutRepeated(values, id, side)]).filter(([, values]) => values.length));
const shorten = value => JSON.stringify(value, (k, v) => ArrayBuffer.isView(v) ? `${v.constructor.name}(${v.length}) ${[...v.slice(0, 4)]}` : typeof v === 'bigint' ? String(v) : v).slice(0, 1500);
function pictureDifference(native, mine) {
  const first = difference({ deleted: native.deleted, inserted: native.inserted }, { deleted: mine.deleted, inserted: mine.inserted }); if (first) return first;
  native.updates = changes(native.updates, 0); mine.updates = changes(mine.updates, 1);
  if (native.updates.size !== mine.updates.size) return `${native.updates.size} updated observables natively, ${mine.updates.size} here`;
  for (const [id, values] of native.updates) { const here = mine.updates.get(partner.get(id)); const d = here ? difference(values, here, 'update') : 'an update of another observable'; if (d) return process.env.SHOW ? `${d}\n${shorten(values)}\n${shorten(here)}` : d; }
  return null;
}

const problems = new Map(), times = []; let position = 0, step = 0, different = 0, note = 'start';
const problem = (text, detail) => { if (!problems.has(text)) problems.set(text, { step, note, detail, count: 0 }); problems.get(text).count++; };
for (const [name, ...parameters] of calls) {
  step++; const started = performance.now(), known = log.length;
  if (name === 'message') { julia.post(new Uint8Array(Buffer.from(parameters[0], 'base64'))); continue; }
  if (name !== 'draw') {
    try { await julia.async[name](...parameters.map(p => typeof p === 'string' ? BigInt(p) : p)); } catch (e) { problem(`the module stopped: ${e.message}`, log.slice(-60).join('')); break; }
    if (name === 'app_init') { const text = julia.exports.app_width && error(); if (text) { console.log(`FAIL ${app}: the app does not start: ${text}\n${log.slice(-12).join('')}`); process.exit(1); } } else times.push(performance.now() - started); continue;
  }
  note = parameters[1];
  let mine; try { mine = bytes(julia.exports.app_draw(), julia.exports.app_length()); } catch (e) { problem(`the module stopped: ${e.message}`, log.slice(-60).join('')); break; }
  times.push(performance.now() - started);
  const failed = error(), length = pictures.readUInt32LE(position), native = new Uint8Array(pictures.subarray(position + 4, position + 4 + length)); position += 4 + length;
  if (failed && !parameters[0]) problem(failed, log.slice(-40).join('').slice(-4000));
  if (!failed && parameters[0]) problem('an error that only native Julia has');
  if (!different && !RUNS_TASKS) { const d = pictureDifference(read(native), read(mine)); if (d) { different = step; problem(`first different picture: ${d.slice(0, process.env.SHOW ? 4000 : 300)}`); } }
}
if (!times.length) times.push(0);
times.sort((a, b) => a - b);
console.log(`${problems.size ? 'FAIL' : 'ok  '} ${app} seed ${seed}: ${step} of ${calls.length} calls, median ${times[times.length >> 1].toFixed(1)} ms, 99 % below ${times[Math.floor(times.length * 0.99)].toFixed(0)} ms, memory ${(julia.memory.buffer.byteLength / 2 ** 20).toFixed(0)} MB`);
for (const [text, { step, note, detail, count }] of problems) console.log(`  ${count} x from call ${step} (${note}): ${text}${detail ? '\n    ' + detail.replaceAll('\n', '\n    ') : ''}`);
process.exit(problems.size ? 1 : 0);
