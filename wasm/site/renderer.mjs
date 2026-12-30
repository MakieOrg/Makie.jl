// Draws backend.jl's messages with WGLMakie's own JavaScript and shaders (wglmakie.mjs is its bundle, unchanged).
globalThis.Bonito = { can_send_to_julia: () => true };        // all that the bundle's plot code asks of Bonito
const WGL = await import('./wglmakie.mjs');

import { messages, observables } from './messages.mjs';

export function prepare(canvas, W, H) {
  const scale = Math.max(1, window.devicePixelRatio || 1);
  const renderer = WGL.threejs_module(canvas), THREE = window.THREE;
  if (!renderer) throw new Error('WebGL is not available');
  let changed = false, root;
  const screen = { renderer, camera: new THREE.PerspectiveCamera(45, 1, 0, 100), canvas, px_per_unit: scale, scalefactor: scale, winscale: 1, request_render: () => { changed = true; } };
  const forget = (parent, scene) => { parent.scene_children = parent.scene_children.filter(child => child !== scene); parent.scene_children.forEach(child => forget(child, scene)); };
  const HANDLERS = {
    glyphs: batch => WGL.insert_glyphs(batch),
    insert_scene: (parent, data) => {
      const scene = WGL.deserialize_scene(data, screen);
      if (parent === null) root = scene; else WGL.find_scene(parent).scene_children.push(scene);
      changed = true;
    },
    delete_scene: id => { forget(root, WGL.find_scene(id)); WGL.delete_scene(id); changed = true; },
    insert: (scene, plots) => WGL.insert_plot(scene, plots),
    delete: plots => WGL.delete_plots(plots),
    update: (id, value) => observables.get(id)?.notify(value),
  };
  const resize = (width, height) => {
    [renderer._width, renderer._height] = [width, height];
    [canvas.width, canvas.height] = [Math.ceil(width * scale), Math.ceil(height * scale)];
    if (canvas.dataset.fill === undefined) canvas.style.width = `${width}px`;
    renderer.setViewport(0, 0, canvas.width, canvas.height);
    screen.picking_target?.dispose();
    screen.picking_target = new THREE.WebGLRenderTarget(canvas.width, canvas.height, { type: THREE.FloatType, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter });
    changed = true;
  };
  resize(W, H);
  const paint = bytes => {
    for (const [kind, ...content] of messages(bytes)) HANDLERS[kind](...content);
    const rendering = changed; changed = false;
    if (rendering) WGL.render_scene(root);
    return rendering;
  };
  const write = (hits, address, length) => {
    const target = new Uint32Array(length), n = Math.min(hits.length, length / 3);
    for (let k = 0; k < n; k++) { const id = BigInt(hits[k][0] ?? 0); target.set([Number(id >> 32n), Number(id & 0xffffffffn), hits[k][1]], 3 * k); }
    return [target, n];
  };
  // called by screen.jl, with `this` as Whisk's access to the module's memory
  const answer = find => function (address, length, x, y, w, h) {
    const [target, n] = write(find(x, y, w, h) ?? [], address, length);
    this.array(Uint32Array, address, length).set(target);
    return n;
  };
  // (WGLMakie's own check, `1 <= x <= width`, is always true in JavaScript, and it fails for positions outside)
  const inside = find => (x, y, range) => x >= 1 && y >= 1 && x <= canvas.width / scale && y <= canvas.height / scale ? find(x, y, range) : [];
  const picking = {
    pick_sorted: answer(inside((x, y, range) => WGL.pick_sorted(root, [x, y], range))),
    pick_closest: answer(inside((x, y, range) => [WGL.pick_closest(root, [x, y], range)])),
    pick_area: answer((x, y, w, h) => WGL.pick_native_matrix(root, x, y, w, h).data),
  };
  return { paint, resize, picking };
}
