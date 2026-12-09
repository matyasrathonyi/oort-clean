// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The hero's piece: the heap and the figure (css/pile.css).
//
// What it shows is the sample Mac of js/sample.js: sixteen things oort clean found, each a piece as large as its
// size (area follows GB on one scale), lying in a heap. They are of five kinds, the lines of the app's Junk list.
// Orange kinds are what rebuilds by itself, which the app ticks; brown kinds are the person's own choice. The large
// figure is the free space.
//
// How it moves:
// - The pieces fall in and stack under gravity: a piece rests on the ground or on whatever is under it. A landing
//   squashes the piece a little on a soft spring; nothing bounces.
// - A clean takes every piece of the ticked kinds, largest first. A piece shrinks into a small pill with its figure,
//   the pill flies in an arc to the free space, and when it lands the figure rolls up and grows into the room the
//   pieces left. A piece that rested on a taken one falls and settles.
// - A press on a piece ticks or unticks its kind. The button always says what a press would free now. With nothing
//   ticked and something gone, the button puts the sample back.
// - It plays by itself while the heap is in view: the heap falls, rests, a clean takes the ticked kinds, a longer
//   rest, the sample comes back, and so on. A press on the button or on a piece makes it the visitor's: it waits for
//   them, and plays on after a quiet spell. It never plays while the keyboard's focus is on it. When the heap comes
//   back into view after a clean nobody watched, it starts from the whole heap; on a phone, where the first screen
//   shows only the top of the heap, the clean is told again as soon as the whole heap is in view.
// Keyboard: one button for each kind (its largest piece); the other pieces follow it.
// Reduced motion: the heap stands from the start, and a clean lands at once.
// Frames run only while something moves. They write transforms and opacity.

import { PILE, HEAP, FREE, GO, gb } from './sample.js';
import { Spring, ticker, still, setDigits, icon, inView, held, H } from './motion.js';

const root = document.getElementById('pile-demo');
if (root) init(root);

function init(root) {
  const q = (s) => root.querySelector(s);
  const hero = root.closest('.hr-hero'), space = q('.pl-space'), air = q('.pl-air');
  const num = q('.pl-num'), fig = q('.pl-n'), btn = q('.pl-clean'), tell = q('.pl-tell'), say = q('.pl-say'), cap = q('.pl-cap');
  if (!space || !fig || !btn) return;
  const narrow = matchMedia('(max-width:899.98px)');

  // ---- the scene's design: its size in units, the scale of a piece (square units to a GB), and for each piece, in
  // the order they fall: where it falls (its left edge) and its shape (width over height). On a wide screen the
  // heap rises to the right of the figure, orange under brown, so a clean makes the brown pieces fall and leaves
  // the figure room to grow. On a narrow screen the heap stands five high under the figure.
  const YARD = {
    wide: { w: 1280, h: 300, k: 2700, drop: [['music', 879, 1.5], ['safari', 738, 1.45], ['trash', 1040, 1.55], ['game', 612, 1.2], ['browser', 894, 1.15],
      ['video', 480, 1.6], ['dmg1', 749, 1.3], ['left1', 611, 1.25], ['player', 372, 1.3], ['dmg2', 1040, 1.5], ['left2', 908, 1.4], ['dmg3', 791, 1.3],
      ['more', 528, 1.25], ['photo', 444, 1.35], ['left3', 662, 1.3], ['chat', 1155, 1.3]] },
    narrow: { w: 360, h: 330, k: 1500, drop: [['music', 0, 1.4], ['safari', 115.4, 1.3], ['browser', 216.1, 1], ['more', 304.2, 1], ['trash', 10, 1.7],
      ['game', 210, 1.2], ['left3', 305, 0.94], ['dmg1', 14, 1.3], ['left1', 111.6, 1.25], ['video', 208, 1.6], ['dmg3', 304, 1.1], ['chat', 308, 1.3],
      ['player', 20, 1.3], ['dmg2', 115, 1.5], ['left2', 212, 1.4], ['photo', 308, 1]] },
  };
  let yard = narrow.matches ? YARD.narrow : YARD.wide;

  // ---- the kinds and the pieces. HEAP lists each kind's largest piece first: that one is the kind's button.
  const kinds = PILE.map((p) => ({ p, ticked: p.ticked, bodies: [] }));
  const bodies = HEAP.map((item) => {
    const kind = kinds.find((k) => k.p.id === item.kind), lead = !kind.bodies.length;
    const el = document.createElement(lead ? 'button' : 'span');
    if (lead) el.type = 'button'; else el.setAttribute('aria-hidden', 'true');
    el.className = `pl-b sh-box${kind.p.ticked ? ' pl-auto' : ''}`;
    const nm = document.createElement('span'); nm.className = 'pl-nm';
    const sz = document.createElement('span'); sz.className = 'pl-sz';
    const [n, u] = gb(item.gb).split(' ');
    const unit = document.createElement('small'); unit.textContent = u;
    sz.append(n, unit);
    const ic = icon(item.icon); ic.classList.add('pl-ic');
    el.append(nm, sz, ic);
    if (lead) { const tk = document.createElement('i'); tk.className = 'pl-tk'; tk.append(icon('check')); el.append(tk); }
    space.append(el);
    const b = { item, kind, lead, el, nm, x: 0, y: 0, w: 0, h: 0, vy: 0, solid: false, shown: false, gone: false,
                sq: new Spring(0, 30, 0.42), out: -1, out2: '' };
    kind.bodies.push(b);
    return b;
  });
  const by = (id) => bodies.find((b) => b.item.id === id);
  const unit = () => space.getBoundingClientRect().width / yard.w || 1;   // px to one unit
  // how many lines (1 or 2) a name needs in the smallest type within a width, or 0 when it does not fit in two
  const pen = document.createElement('canvas').getContext('2d');
  function wrap(text, room, px = 11) {
    pen.font = `600 ${px}px ${getComputedStyle(root).fontFamily}`;
    const wide = (t) => pen.measureText(t).width;
    if (wide(text) <= room) return 1;
    const words = text.split(' ');
    for (let i = 1; i < words.length; i++) if (wide(words.slice(0, i).join(' ')) <= room && wide(words.slice(i).join(' ')) <= room) return 2;
    return 0;
  }
  function shape() {
    const u = unit();
    for (const [id, x, a] of yard.drop) {
      const b = by(id);
      b.w = Math.sqrt(yard.k * b.item.gb * a); b.h = (yard.k * b.item.gb) / b.w; b.x = x;
      b.el.style.width = `calc(var(--u) * ${b.w.toFixed(1)})`; b.el.style.height = `calc(var(--u) * ${b.h.toFixed(1)})`;
      // what a piece has room to say: its full name and mark (l), a short name over its size (m), a short name
      // in the smallest type over its size (n), or its mark and its size (s). The numbers are the type and the
      // insets css/pile.css gives each kind; a name must fit whole, on one line or two.
      const wp = b.w * u, hp = b.h * u, tight = narrow.matches;
      const mid = tight ? 16 + 2 * 1.16 * 11 + 2 + 13 : 18 * u + 2 * 1.16 * Math.max(11, 12.5 * u) + 2 + Math.max(13, 17 * u);
      let size = wp >= 140 && hp >= 88 ? 'l' : wp >= (tight ? 72 : 84) && hp >= mid ? 'm' : 's';
      if (size === 's') {
        const pad = tight ? 4 : 7, lh = tight ? 1.05 : 1.1, sz = tight ? 12 : 13, room = wp - 2 * pad - 1;
        const lines = wrap(b.item.short, room);
        if (lines && hp >= 2 * pad + lines * 11 * lh + 1 + sz) size = 'n';
      }
      b.el.dataset.size = size;
      b.el.classList.toggle('is-bare', size === 's' && hp < 46);
      let name = size === 'l' ? b.item.name : b.item.short;
      if (size === 'm' && b.item.tiny) {         // a middle piece with the tick box has less room for its name
        const px = tight ? 11 : Math.max(11, 12.5 * u), room = wp - (tight ? 14 : 18 * u) - (b.lead ? (tight ? 22 : 26 * u) : 0) - 1;
        if (!wrap(name, room, px)) name = b.item.tiny;
      }
      b.nm.textContent = name;
    }
  }
  function label(k) {
    const here = k.bodies.some((b) => !b.gone);
    for (const b of k.bodies) b.el.classList.toggle('is-on', k.ticked);
    const lead = k.bodies[0].el, n = k.bodies.length;
    lead.setAttribute('aria-pressed', k.ticked ? 'true' : 'false');
    lead.setAttribute('aria-label', `${k.p.name}, ${gb(k.p.gb)}${n > 1 ? `, ${n} things` : ''}. ${!here ? 'Gone.' : k.ticked ? 'Ticked: a clean takes it.' : 'Not ticked: it stays.'}`);
  }

  // ---- gravity: a piece rests on the ground or on the highest solid piece under it
  const G = 3000;
  const under = (b) => {
    let top = yard.h;
    for (const o of bodies) {
      if (o === b || !o.solid || o.y < b.y + b.h - 1) continue;
      if (Math.min(b.x + b.w, o.x + o.w) - Math.max(b.x, o.x) > 2) top = Math.min(top, o.y);
    }
    return top;
  };
  function fall(b) {
    b.vy += G * H;
    let y = b.y + b.vy * H;
    const floor = under(b) - b.h;
    if (y >= floor) {
      y = floor;
      if (b.vy > 240) b.sq.v += Math.min(b.vy, 1700) * 0.0019;   // the landing's squash
      b.vy = 0;
    }
    const moved = y !== b.y;
    b.y = y;
    return moved || b.vy !== 0;
  }
  const lowFirst = () => [...bodies].sort((p, r) => (r.y + r.h) - (p.y + p.h));
  // every solid piece at rest, at once (the first frame, reduced motion, a change of layout)
  function settle() {
    for (let i = 0; i < 4000; i++) {
      let busy = false;
      for (const b of lowFirst()) if (b.solid && fall(b)) busy = true;
      if (!busy) break;
    }
    for (const b of bodies) { b.vy = 0; b.sq.jump(0); }
  }

  // ---- the figure: the free space, and how large it stands. On a wide screen it stands beside the heap and may
  // grow only as far as the heap's left edge; on a narrow one it has its own row and keeps its size.
  let free = FREE, digitW = 0;
  const grow = new Spring(narrow.matches ? 1 : 0.86, 26, 0.5);
  const sizeFor = (f) => 0.86 + 0.14 * Math.min(1, (f - FREE) / GO) + 0.03 * Math.max(0, (f - FREE - GO) / GO);
  function nudge() {
    // under 10 GB the figure has one blank leading position: move it left by one figure, so its ink is on the margin
    if (!fig.digitsSet) { fig.style.marginLeft = ''; digitW = 0; return; }
    const p = document.createElement('span');
    p.textContent = '0'; p.style.cssText = 'position:absolute;visibility:hidden;font-variant-numeric:tabular-nums';
    fig.append(p);
    digitW = p.getBoundingClientRect().width / (grow.x || 1);
    p.remove();
    fig.style.marginLeft = free < 9.95 ? `${-digitW}px` : '';
  }
  function sized(instant) {
    let s = 1;
    const wide = num.offsetWidth - (free < 9.95 ? digitW : 0), u = unit();
    if (!narrow.matches) {
      s = sizeFor(free);
      let edge = Infinity;                       // the heap's left edge, in units
      for (const b of bodies) if (!b.gone) edge = Math.min(edge, b.x);
      if (wide > 0 && edge < Infinity) s = Math.min(s, ((edge - 30) * u) / wide);
    } else if (wide > 0) {
      // under the figure lies the heap: the figure grows downward as far as the highest piece still there
      s = 1 + 0.9 * Math.min(1, Math.max(0, (free - FREE) / GO));
      let top = yard.h;
      for (const b of bodies) if (!b.gone && b.shown) top = Math.min(top, b.y);
      const high = num.offsetHeight, gap = space.getBoundingClientRect().top - num.getBoundingClientRect().top - high;
      s = Math.max(1, Math.min(s, root.clientWidth / wide, (high + gap + top * u - 12) / high));
    }
    grow.to = s;
    if (instant) grow.jump(s);
  }
  function setFree(v, o) {
    free = +v.toFixed(1);
    setDigits(fig, free, o);
    nudge();
    sized(o && o.instant);
    hero?.style.setProperty('--hr-clean', Math.min(1, Math.max(0, (free - FREE) / GO)).toFixed(3));
  }

  // ---- the tokens: a piece's figure on its way to the free space
  const tokens = [];
  function launch(b) {
    const el = document.createElement('span');
    el.className = 'pl-tok';
    el.textContent = `+${gb(b.item.gb)}`;
    air.append(el);
    const R = root.getBoundingClientRect(), r = b.el.getBoundingClientRect(), n = num.getBoundingClientRect(), t = el.getBoundingClientRect();
    const from = [r.left + r.width / 2 - R.left - t.width / 2, r.top + r.height / 2 - R.top - t.height / 2];
    let to = [n.left + Math.min(n.width, 420) * 0.5 - R.left - t.width / 2, n.top - R.top - t.height * 1.15];   // just over the figure
    if (cap) {                                   // the figure's caption is there: land beside its words, not on them
      const w = document.createRange(); w.selectNodeContents(cap);
      const c = w.getBoundingClientRect();
      if (c.width) to = [c.right + (narrow.matches ? 8 : 16) - R.left, c.top + c.height / 2 - R.top - t.height / 2];
    }
    tokens.push({ el, from, to, lift: Math.min(from[1], to[1]) - 60 - Math.abs(from[0] - to[0]) * 0.07, t: 0, gb: b.item.gb });
  }
  const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

  // ---- one loop
  // (figures that land close together are added in one step, so the digits roll a few times, not once per piece)
  let owed = 0, setAt = -1e9;
  const loop = ticker((now) => {
    let busy = false;
    for (const b of lowFirst()) {
      if (b.solid && fall(b)) busy = true;
      if (!b.sq.step()) busy = true;
      if (b.out >= 0 && b.out < 1) { b.out = Math.min(1, b.out + (H * 1000) / 340); busy = true; }
    }
    for (let i = tokens.length - 1; i >= 0; i--) {
      const k = tokens[i];
      k.t = Math.min(1, k.t + (H * 1000) / 620);
      if (k.t >= 1) { k.el.remove(); tokens.splice(i, 1); owed += k.gb; grow.v += 0.4; }
      busy = true;
    }
    if (owed && (!tokens.length || now - setAt >= 380)) { setFree(free + owed); owed = 0; setAt = now; }
    if (!grow.step()) busy = true;
    return busy;
  }, draw);
  function draw() {
    for (const b of bodies) {
      const s = Math.max(-0.2, Math.min(0.2, b.sq.x)), e = b.out < 0 ? 0 : ease(b.out);
      const sx = (1 + s * 0.55) * (1 - 0.72 * e), sy = (1 - s) * (1 - 0.72 * e);
      const out = `${b.x.toFixed(1)},${b.y.toFixed(1)},${sx.toFixed(4)},${sy.toFixed(4)},${e.toFixed(3)},${b.shown}`;
      if (out === b.out2) continue;
      b.out2 = out;
      const st = b.el.style;
      st.transform = `translate(calc(var(--u) * ${b.x.toFixed(1)}),calc(var(--u) * ${(b.y - b.h * 0.28 * e).toFixed(1)})) scale(${sx.toFixed(4)},${sy.toFixed(4)})`;
      // a piece falling in shows only once it is inside the scene, so it never passes over the title's button or,
      // on a narrow screen, over the figure
      const inn = Math.max(0, Math.min(1, (b.y + 6) / 26));
      st.opacity = b.shown ? ((1 - e * e) * inn).toFixed(3) : '0';
      st.visibility = !b.shown || e >= 1 || inn === 0 ? 'hidden' : '';   // above the scene it takes no press either
    }
    for (const k of tokens) {
      const t = ease(k.t), u = 1 - t;
      const x = u * u * k.from[0] + 2 * u * t * ((k.from[0] + k.to[0]) / 2) + t * t * k.to[0];
      const y = u * u * k.from[1] + 2 * u * t * k.lift + t * t * k.to[1];
      k.el.style.transform = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px) scale(${(0.6 + 0.4 * Math.min(1, k.t * 5) - 0.15 * t).toFixed(3)})`;
      k.el.style.opacity = (Math.min(1, k.t * 6) * (k.t > 0.8 ? (1 - k.t) / 0.2 : 1)).toFixed(3);
    }
    num.style.transform = `scale(${grow.x.toFixed(4)})`;
  }

  // ---- what the button and the line say
  const NOTE = tell.textContent, NOTE_DONE = 'The rest is yours. Press a piece to tick it.';
  let state = 'idle', mine = false, noteT = 0;   // idle (the heap is falling in), rest, clean; mine: the visitor took it
  const left = (k) => k.bodies.some((b) => !b.gone);
  const ticked = () => kinds.filter((k) => k.ticked && left(k));
  const off = () => btn.getAttribute('aria-disabled') === 'true';
  function button() {
    const sum = +ticked().reduce((s, k) => s + k.p.gb, 0).toFixed(1), anyGone = bodies.some((b) => b.gone);
    const back = !sum && anyGone;
    btn.textContent = sum ? `Clean ${gb(sum)}` : back ? 'Put the sample back' : 'Nothing is ticked';
    btn.classList.toggle('is-quiet', !sum);
    btn.classList.toggle('is-lit', !!sum && !mine && (state === 'idle' || state === 'clean'));   // while it plays by itself the button stays lit
    btn.setAttribute('aria-disabled', state === 'clean' || state === 'idle' || (!sum && !back) ? 'true' : 'false');
  }
  function note(text) {
    clearTimeout(noteT);
    // what is left is the visitor's to tick: said only once they have taken the piece, never while it plays by itself
    const t = text || (mine && bodies.some((x) => x.gone) && kinds.some((k) => left(k) && !k.ticked) ? NOTE_DONE : NOTE);
    if (tell.textContent === t) return;
    if (still.matches) { tell.textContent = t; return; }
    tell.classList.add('is-out');
    noteT = setTimeout(() => { tell.textContent = t; tell.classList.remove('is-out'); }, 160);
  }

  // ---- the scene
  function stand(instant) {                       // the whole heap, standing or falling in
    loop.clear();
    tokens.splice(0).forEach((k) => k.el.remove());
    owed = 0;
    shape();
    bodies.forEach((b) => { b.gone = false; b.out = -1; b.vy = 0; b.sq.jump(0); });
    kinds.forEach((k) => { k.ticked = k.p.ticked; label(k); });
    setFree(FREE, instant ? { instant: true } : undefined);
    note();
    if (instant || still.matches) {
      for (const [id] of yard.drop) { const b = by(id); b.solid = true; b.shown = true; b.y = -b.h; settle(); }
      state = 'rest'; button(); draw(); loop.wake();
      return;
    }
    state = 'idle'; button();
    bodies.forEach((b) => { b.solid = false; b.shown = false; b.y = -b.h - 40; });
    yard.drop.forEach(([id], i) => loop.later(120 + i * 75, () => { const b = by(id); b.solid = true; b.shown = true; b.y = Math.min(-b.h - 30, under(b) - b.h - 220); b.vy = 420; }));
    loop.later(120 + yard.drop.length * 75 + 640, () => { state = 'rest'; button(); });
  }
  function clean() {
    const going = ticked().flatMap((k) => k.bodies.filter((b) => !b.gone)).sort((a, b) => b.item.gb - a.item.gb);
    if (!going.length || state !== 'rest') return;
    const sum = going.reduce((s, b) => s + b.item.gb, 0), GAP = 130;
    const done = () => { kinds.forEach((k) => { if (!left(k)) k.ticked = false; label(k); }); };
    if (still.matches) {
      going.forEach((b) => { b.gone = true; b.solid = false; b.shown = false; });
      done(); settle(); setFree(free + sum, { instant: true }); button(); note(); draw(); loop.wake();
      if (mine) say.textContent = `${gb(sum)} freed. ${gb(free)} free now.`;
      return;
    }
    state = 'clean'; button();
    going.forEach((b, i) => {
      loop.later(i * GAP, () => { b.gone = true; b.solid = false; b.out = 0; b.sq.v += 0.9; sized(); });
      loop.later(i * GAP + 90, () => launch(b));
    });
    loop.later((going.length - 1) * GAP + 90 + 700, () => {
      done();
      state = 'rest'; button(); note(); sized();
      if (mine) say.textContent = `${gb(sum)} freed. ${gb(free)} free now.`;
    });
  }

  // ---- playing by itself
  // FIRST counts from the start of the fall (about 2 s): the clean begins inside the first three seconds
  const FIRST = 2700, REST = 2600, REST_DONE = 3600, QUIET = 14000;
  let auto = 0, quiet = 0, onScreen = false, started = false;
  let whole = false, replay = false;              // the heap is wholly in view; a clean began while it was not
  const stop = () => { clearTimeout(auto); auto = 0; };
  function play() {
    stop();
    if (mine || held(root) || !onScreen || still.matches || document.hidden) return;
    const done = bodies.some((b) => b.gone);
    auto = setTimeout(() => {
      if (held(root) || state !== 'rest') { play(); return; }
      if (done) { replay = false; stand(); } else { if (!whole) replay = true; press(); clean(); }
      play();
    }, done ? (replay && whole ? 900 : REST_DONE) : state === 'idle' ? FIRST : REST);
  }
  // the clean it plays by itself begins with the button going down, as under a finger: one press
  function press() { btn.classList.add('is-down'); setTimeout(() => btn.classList.remove('is-down'), 320); }
  function theirs() {                             // the visitor took it: wait for them, play on after a quiet spell
    mine = true; stop();
    clearTimeout(quiet);
    quiet = setTimeout(function again() { if (held(root)) { quiet = setTimeout(again, QUIET); return; } mine = false; play(); }, QUIET);
  }

  // ---- the visitor
  btn.addEventListener('click', () => {
    if (off()) return;
    theirs();
    if (ticked().length) clean(); else { say.textContent = ''; stand(); }
  });
  for (const k of kinds) {
    const hot = (on) => k.bodies.forEach((b) => b.el.classList.toggle('is-hot', on));
    const lead = k.bodies[0].el;
    for (const b of k.bodies) {
      b.el.addEventListener('click', () => {
        if (!left(k) || state === 'clean' || state === 'idle') return;
        theirs();
        k.ticked = !k.ticked; label(k); button();
        if (!still.matches) { k.bodies.forEach((o, i) => loop.later(i * 28, () => { o.sq.v += 1.1; })); }
        // a press names the piece too: a phone has no pointer to point with
        note(`${b.item.name}, ${gb(b.item.gb)}. ${k.ticked ? 'Ticked: a clean takes it.' : 'Not ticked: it stays.'}`);
      });
      b.el.addEventListener('pointerenter', (e) => {
        if (e.pointerType === 'touch' || b.gone) return;
        hot(true); note(`${b.item.name}, ${gb(b.item.gb)}. ${k.p.what}`);
      });
      b.el.addEventListener('pointerleave', () => { hot(false); note(); });
    }
    // the keyboard's focus on a kind's button shows on every piece of the kind
    lead.addEventListener('focus', () => {
      if (!lead.matches(':focus-visible')) return;
      k.bodies.forEach((b) => b.el.classList.add('is-key'));
      note(`${k.p.name}, ${gb(k.p.gb)}. ${k.p.what}`);
    });
    lead.addEventListener('blur', () => { k.bodies.forEach((b) => b.el.classList.remove('is-key')); note(); });
  }

  // ---- start
  root.classList.add('pl-js');
  btn.hidden = false;
  shape();
  kinds.forEach(label);
  if (still.matches) stand(true);
  else { bodies.forEach((b) => { b.shown = false; }); setFree(FREE, { instant: true }); button(); draw(); }
  // the heap is what is watched: on a narrow screen it lies under the figure, and a clean nobody saw tells nothing
  inView(space, (on) => {
    onScreen = on;
    if (!on) { stop(); return; }
    if (still.matches) return;
    if (!started || (!mine && state === 'rest' && bodies.some((b) => b.gone))) { started = true; stand(); }
    play();
  }, 0.6);
  // a phone shows only the top of the heap at first: when the whole heap comes into view after a clean that began
  // without it, the sample comes back at once and the clean is told again, in full
  inView(space, (on) => {
    whole = on;
    if (on && replay && !mine && !still.matches) play();
  }, 0.97);
  root.addEventListener('focusin', () => { if (held(root)) stop(); });
  root.addEventListener('focusout', () => setTimeout(play, 0));
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : play()));
  narrow.addEventListener('change', () => { yard = narrow.matches ? YARD.narrow : YARD.wide; if (started) stand(true); else shape(); });
  still.addEventListener('change', () => { stop(); if (still.matches) stand(true); else play(); });
  // a piece's words follow its size on the screen
  let sizeT = 0;
  addEventListener('resize', () => { clearTimeout(sizeT); sizeT = setTimeout(() => { shape(); nudge(); sized(); loop.wake(); }, 120); });
  const again = () => { shape(); nudge(); sized(true); draw(); };
  document.addEventListener('DOMContentLoaded', again);
  addEventListener('load', again);
  document.fonts?.ready.then(again);
}
