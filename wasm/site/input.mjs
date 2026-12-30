// Turns the browser's input into the calls page.jl understands.
const LETTER = /^Key[A-Z]$/, DIGIT = /^Digit[0-9]$/, FUNCTION = /^F([1-9]|1[0-9]|2[0-4])$/;
// the browser's names of keys -> GLFW's codes, which are Makie's
const KEYS = {
  Space: 32, Quote: 39, Comma: 44, Minus: 45, Period: 46, Slash: 47, Semicolon: 59, Equal: 61, BracketLeft: 91, Backslash: 92, BracketRight: 93, Backquote: 96,
  Escape: 256, Enter: 257, Tab: 258, Backspace: 259, Insert: 260, Delete: 261, ArrowRight: 262, ArrowLeft: 263, ArrowDown: 264, ArrowUp: 265, PageUp: 266, PageDown: 267, Home: 268, End: 269,
  NumpadEnter: 335, ShiftLeft: 340, ControlLeft: 341, AltLeft: 342, MetaLeft: 343, ShiftRight: 344, ControlRight: 345, AltRight: 346, MetaRight: 347,
};
const MODIFIERS = [['shiftKey', 340, 344], ['ctrlKey', 341, 345], ['altKey', 342, 346], ['metaKey', 343, 347]];
const RELEASED = 0, PRESSED = 1, REPEATED = 2;
const [MOVE, SCROLL, PRESS, RELEASE, BIT] = [0, 3, [1, 4, 6], [2, 5, 7], [1, 4, 2]];       // left, middle, right

// Letters follow the keyboard layout, all other keys their place on the keyboard.
function keyCode(event) {
  if (/^[a-z]$/i.test(event.key)) return event.key.toUpperCase().charCodeAt(0);
  if (LETTER.test(event.code)) return event.code.charCodeAt(3);
  if (DIGIT.test(event.code)) return event.code.charCodeAt(5);
  const f = FUNCTION.exec(event.code);
  return f ? 289 + Number(f[1]) : KEYS[event.code];
}

// `send(name, ...arguments)` queues a call of the module; `size()` is the figure's size
export function listen(canvas, size, send) {
  const position = e => { const r = canvas.getBoundingClientRect(), [w, h] = size(); return [(e.clientX - r.left) * w / r.width, (e.clientY - r.top) * h / r.height]; };
  let held = 0;
  const buttons = (e, now) => {
    for (let k = 0; k < 3; k++) {
      if ((now & BIT[k]) && !(held & BIT[k])) send('app_mouse', BigInt(PRESS[k]), ...position(e));
      if (!(now & BIT[k]) && (held & BIT[k])) send('app_mouse', BigInt(RELEASE[k]), ...position(e));
    }
    held = now;
  };
  const down = new Set();
  const key = (code, action) => {
    if (!code || (action === PRESSED) === down.has(code) && action !== REPEATED) return;
    action === RELEASED ? down.delete(code) : down.add(code);
    send('app_key', BigInt(code), BigInt(action));
  };
  const releaseAll = () => { for (const code of [...down]) key(code, RELEASED); };
  const modifiers = e => { for (const [name, left, right] of MODIFIERS) { if (e[name] && !down.has(left) && !down.has(right)) key(left, PRESSED); if (!e[name]) { key(left, RELEASED); key(right, RELEASED); } } };
  const move = e => { send('app_mouse', BigInt(MOVE), ...position(e)); };

  canvas.tabIndex = 0;
  canvas.addEventListener('pointermove', e => { move(e); if (e.buttons !== held) buttons(e, e.buttons); });
  canvas.addEventListener('pointerdown', e => { e.preventDefault(); canvas.focus({ preventScroll: true }); canvas.setPointerCapture(e.pointerId); move(e); modifiers(e); buttons(e, e.buttons); });
  canvas.addEventListener('pointerup', e => { move(e); buttons(e, e.buttons); });
  canvas.addEventListener('pointercancel', e => buttons(e, 0));
  canvas.addEventListener('contextmenu', e => e.preventDefault());
  canvas.addEventListener('mousedown', e => { if (e.button === 1) e.preventDefault(); });      // no autoscroll
  canvas.addEventListener('wheel', e => { e.preventDefault(); send('app_mouse', BigInt(SCROLL), 0, -Math.sign(e.deltaY)); }, { passive: false });

  // keys go to the figure unless another element of the page has the focus
  const forFigure = () => document.activeElement === canvas || document.activeElement === document.body;
  addEventListener('keydown', e => {
    if (!forFigure()) return;
    const command = e.ctrlKey || e.metaKey, pasting = command && e.key.toLowerCase() === 'v';      // arrives as a paste event
    if (pasting) return;
    if ((!command || e.key.toLowerCase() === 'a') && document.activeElement === canvas) e.preventDefault();       // no scrolling, no selecting of the page
    modifiers(e); key(keyCode(e), e.repeat ? REPEATED : PRESSED);
    if (!command && [...e.key].length === 1) send('app_text', 0n, BigInt(e.key.codePointAt(0)));
  });
  addEventListener('keyup', e => { if (e.key === 'Meta') releaseAll(); else key(keyCode(e), RELEASED); });      // macOS reports no other release while Command is held
  addEventListener('blur', releaseAll);
  addEventListener('paste', e => {
    if (!forFigure()) return;
    for (const character of e.clipboardData.getData('text')) send('app_text', 1n, BigInt(character.codePointAt(0)));
    send('app_text', 2n, 0n);
  });
}
