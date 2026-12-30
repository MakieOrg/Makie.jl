// Reads what backend.jl sends: a list of messages per frame.
class Observable {
  callbacks = new Set();
  constructor(id, value) { this.id = id; this.value = value; }
  on(f) { this.callbacks.add(f); }
  off(f) { this.callbacks.delete(f); }
  notify(value) { this.value = value; for (const f of [...this.callbacks]) f(value); }
}
export const observables = new Map();

export function* messages(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength), text = new TextDecoder();
  let i = 0;
  const count = () => { const n = view.getUint32(i, true); i += 4; return n; };
  const array = (Type, n = count()) => { const from = bytes.byteOffset + i; i += n * Type.BYTES_PER_ELEMENT; return new Type(bytes.buffer.slice(from, bytes.byteOffset + i)); };
  const list = () => Array.from({ length: count() }, value);
  const dict = () => { const result = {}; for (let n = count(); n > 0; n--) { const key = value(); result[key] = value(); } return result; };
  const ndarray = () => { const size = value(); return { size, array: value() }; };
  const observable = () => {
    const id = value(), current = value();
    if (!observables.has(id)) observables.set(id, new Observable(id, current));
    observables.get(id).value = current;
    return observables.get(id);
  };
  const number = () => { i += 8; return view.getFloat64(i - 8, true); };
  const READ = [() => null, () => false, () => true, number, () => text.decode(array(Uint8Array)), list, dict,       // in the order of Tag
    () => array(Float32Array), () => array(Int32Array), () => array(Uint32Array), () => array(Uint8Array), ndarray, observable];
  function value() { return READ[view.getUint8(i++)](); }
  while (i < bytes.length) yield value();
}
