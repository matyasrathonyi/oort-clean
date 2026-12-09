// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// System Data, explained (css/system.css). Storage settings shows one grey block; here it breaks into three pieces,
// each with its own words: what oort clean frees, what is yours to do, what macOS looks after.
//
// The words and figures are sample.js's CAUSES (the app's own names and sentences) and the Map's split of Caches
// and logs; this script writes them into the markup again from there, so the page never drifts from the sample.
//
// The opening, once, when the block is first seen (ms on the loop's clock):
//   0      the block gathers: its seams show along the cuts and it draws in a little, as if taking the strain
//   620    it breaks: the face lets go, the block gives outward once, and each piece springs to its place with its
//          gap, largest first, 17 ms apart, with a little give
//   900    each piece takes its own tone, in the same order
//   1120   each piece's words settle in; the sum under the block counts up piece by piece to 114.7 GB
//   1400   the orange part, what one press frees, grows out of the left of Caches and logs
// "Close it" runs it back. "Show the 5 parts" opens the quiet piece (css: its row opens and the parts rise in).
// The closed block is the open one with every gap taken out, centred on the same place: each piece is moved and
// scaled onto its share of it, so the face fits exactly over the pieces at every width.
// Off screen mid-run, the run lands at once. Reduced motion: the block stands open; a press lands at once.

import { CAUSES, SYSTEM, MAP } from './sample.js';
import { Spring, ticker, inView, still, setDigits, held } from './motion.js';

const root = document.getElementById('system-demo');
if (root) init(root);

function init(root) {
  const q = (s) => root.querySelector(s);
  const block = q('.sy-block'), face = q('.sy-face'), again = q('.sy-again'), sumN = q('.sy-sum-n');
  const more = q('.sy-more'), osEl = q('.sy-p-os');
  const P = ['clean', 'you', 'os'].map((k) => q(`.sy-p-${k}`));
  if (!block || !face || !again || !sumN || !more || P.some((x) => !x)) return;

  // ---- the words and figures, from sample.js
  const f = (v) => `${v.toFixed(1)} GB`;
  const r1 = (v) => Math.round(v * 10) / 10;
  const sum = (l) => r1(l.reduce((a, c) => a + c.gb, 0));
  const G = {
    clean: CAUSES.filter((c) => c.act === 'clean'),
    you: CAUSES.filter((c) => c.act === 'you'),
    os: CAUSES.filter((c) => c.act === 'macos' || c.act === 'none'),
  };
  const size = { clean: sum(G.clean), you: sum(G.you), os: sum(G.os) };
  const put = (sel, t, el = root) => { const e = el.querySelector(sel); if (e) e.textContent = t; };
  put('.sy-face-v', f(SYSTEM));
  const c = G.clean[0];
  put('.sy-pn', c.name, P[0]); put('.sy-pv', f(c.gb), P[0]); put('.sy-what', c.what, P[0]);
  const kids = MAP.find((b) => b.id === 'system').kids.find((k) => k.name === c.name)?.kids || [];
  const go = sum(kids.filter((k) => k.go)), rest = kids.filter((k) => !k.go);
  put('.sy-go-v', f(go)); put('.sy-rest-v', f(sum(rest))); put('.sy-rest-n', rest.map((k) => k.name).join(', '));
  const goEl = q('.sy-go'), restEl = q('.sy-rest');
  if (goEl && restEl) { goEl.style.flexGrow = String(go); restEl.style.flexGrow = String(sum(rest)); }
  put('.sy-pv', f(size.you), P[1]);
  for (const x of G.you) {
    const li = q(`.sy-item.sy-c-${x.id}`);
    if (li) { put('.sy-in-n', x.name, li); put('.sy-in-v', f(x.gb), li); put('.sy-todo', x.todo, li); }
  }
  put('.sy-pv', f(size.os), P[2]);
  for (const x of G.os) {
    const li = q(`.sy-os-part.sy-c-${x.id}`);
    if (li) { put('.sy-on', x.name, li); put('.sy-ov', f(x.gb), li); put('.sy-ow', x.what, li); put('.sy-ot', x.todo, li); }
  }
  // the two top pieces are as wide as their sizes
  block.style.gridTemplateColumns = `${size.clean}fr ${size.you}fr`;

  root.classList.add('sy-js');
  again.hidden = false;
  more.hidden = false;
  more.textContent = `Show the ${G.os.length} parts`;

  // ---- springs. Per piece: c 1 closed, 0 open; m the grey over its tone (1 grey); l its words (1 shown);
  // h the lift under the pointer (px). The block: g its scale; the face and its seams; o the orange part's growth.
  const S = P.map((el, i) => ({
    el, key: ['clean', 'you', 'os'][i], mute: el.querySelector('.sy-mute'), words: el.querySelector('.sy-in'),
    c: new Spring(1), m: new Spring(1), l: new Spring(0), h: new Spring(0, 30, .7),
    shut: { x: 0, y: 0, sx: 1, sy: 1 }, tf: '',
  }));
  const order = [...S].sort((a, b) => size[b.key] - size[a.key]);   // largest first
  const cum = []; order.reduce((a, s, i) => (cum[i] = r1(a + size[s.key])), 0);
  const g = new Spring(1), faceOp = new Spring(1), seamOp = new Spring(0), o = new Spring(0, 22, .72);
  const seams = document.createElement('div');
  face.prepend(seams);
  let mode = 'shut', seen = false;

  // ---- places. The closed block: every gap between tracks taken out, centred in the open block.
  function tracks(list) { return list.split(' ').map(parseFloat).filter((v) => v > 0); }
  function measure() {
    const cs = getComputedStyle(block);
    const gap = parseFloat(cs.columnGap) || 0, rgap = parseFloat(cs.rowGap) || 0;
    const cols = tracks(cs.gridTemplateColumns), rows = tracks(cs.gridTemplateRows);
    const ends = (t, gp) => { let a = 0; return t.slice(0, -1).map((w) => (a += w + gp) - gp); };
    const cx = ends(cols, gap), ry = ends(rows, rgap);
    const hx = cx.length * gap / 2, hy = ry.length * rgap / 2;
    // a point of the open block on the closed one: less the gaps before it, plus half of all of them
    const mx = (x) => x - cx.filter((e) => e < x - .5).length * gap + hx;
    const my = (y) => y - ry.filter((e) => e < y - .5).length * rgap + hy;
    // layout boxes, not the drawn ones: the pieces and the block may be moved or scaled right now
    const box = { width: block.offsetWidth, height: block.offsetHeight };
    seams.textContent = '';
    for (const s of S) {
      const r = { width: s.el.offsetWidth, height: s.el.offsetHeight };
      const x0 = s.el.offsetLeft, y0 = s.el.offsetTop, x1 = x0 + r.width, y1 = y0 + r.height;
      const X0 = mx(x0), Y0 = my(y0), X1 = mx(x1), Y1 = my(y1);
      s.shut = { x: (X0 + X1) / 2 - (x0 + x1) / 2, y: (Y0 + Y1) / 2 - (y0 + y1) / 2, sx: (X1 - X0) / r.width, sy: (Y1 - Y0) / r.height };
      // the seams: each piece's inner edges on the closed block (face coordinates)
      const W = box.width - 2 * hx, H = box.height - 2 * hy, e = 1.5;
      const line = (x, y, w, h) => { const d = document.createElement('i'); d.className = 'sy-seam'; Object.assign(d.style, { left: `${x}px`, top: `${y}px`, width: `${w}px`, height: `${h}px` }); seams.append(d); };
      if (X1 - hx < W - 1) line(X1 - hx - .5 + e, Y0 - hy + e, 1, Y1 - Y0);
      if (Y1 - hy < H - 1) line(X0 - hx + e, Y1 - hy - .5 + e, X1 - X0, 1);
    }
    // the face reaches 1.5 px past the pieces, so no edge of a piece (or its grey's 1 px bleed) shows along a cut
    face.style.inset = `${hy - 1.5}px ${hx - 1.5}px`;
  }

  // ---- the loop
  const springs = () => [g, faceOp, seamOp, o, ...S.flatMap((s) => [s.c, s.m, s.l, s.h])];
  const tk = ticker(() => {
    let busy = false;
    for (const sp of springs()) if (!sp.step()) busy = true;
    return busy;
  }, draw);
  function draw() {
    for (const s of S) {
      const k = s.c.x, z = s.shut;
      const tf = `translate3d(${(z.x * k).toFixed(2)}px,${(z.y * k + s.h.x).toFixed(2)}px,0)`
        + (k ? ` scale(${(1 + (z.sx - 1) * k).toFixed(4)},${(1 + (z.sy - 1) * k).toFixed(4)})` : '');
      if (tf !== s.tf) { s.el.style.transform = tf; s.tf = tf; }
      s.mute.style.opacity = s.m.x.toFixed(3);
      const l = Math.max(0, Math.min(1, s.l.x));
      s.words.style.opacity = l.toFixed(3);
      s.words.style.transform = l < 1 ? `translate3d(0,${((1 - l) * 8).toFixed(2)}px,0)` : '';
    }
    block.style.transform = g.x !== 1 ? `scale(${g.x.toFixed(4)})` : '';
    face.style.opacity = faceOp.x.toFixed(3);
    seams.style.opacity = seamOp.x.toFixed(3);
    if (goEl) goEl.style.transform = o.x < 1 ? `scaleX(${Math.max(0, o.x).toFixed(4)})` : (o.x > 1 ? `scaleX(${o.x.toFixed(4)})` : '');
  }

  // ---- open and close
  function setState(open) {
    root.classList.toggle('is-shut', !open);
    for (const s of S) s.el.inert = !open;
    again.textContent = open ? 'Close it' : 'Open it';
  }
  function jumpTo(open) {
    tk.clear();
    mode = open ? 'open' : 'shut';
    for (const s of S) { s.c.jump(open ? 0 : 1); s.m.jump(open ? 0 : 1); s.l.jump(open ? 1 : 0); s.h.jump(0); }
    g.jump(1); faceOp.jump(open ? 0 : 1); seamOp.jump(0); o.jump(open ? 1 : 0);
    if (!open) setMore(false);
    setDigits(sumN, open ? SYSTEM : 0, { instant: true });
    setState(open);
    draw();
  }
  const at = (ms, fn) => tk.later(ms, fn);
  function open() {
    tk.clear();
    mode = 'opening';
    setDigits(sumN, 0, { instant: true });
    for (const s of S) { s.c.w = 17; s.c.z = .6; s.m.w = 11; s.m.z = 1; s.l.w = 20; s.l.z = 1; }
    seamOp.w = 10; seamOp.to = 1;
    g.w = 9; g.z = 1; g.to = .986;
    at(620, () => { faceOp.w = 40; faceOp.to = 0; g.w = 16; g.z = .42; g.to = 1; });
    order.forEach((s, i) => {
      at(620 + i * 17, () => { s.c.to = 0; });
      at(900 + i * 17, () => { s.m.to = 0; });
      at(1120 + i * 17, () => { s.l.to = 1; setDigits(sumN, cum[i], i ? { last: i === order.length - 1 } : { instant: true }); });
    });
    at(1120, () => setState(true));
    at(1400, () => { o.to = 1; });
    at(1260, () => { seamOp.jump(0); });
    at(1900, () => { mode = 'open'; });
    tk.wake();
  }
  function close() {
    tk.clear();
    mode = 'closing';
    setMore(false);
    setState(false);
    o.to = 0;
    for (const s of S) { s.l.w = 40; s.l.to = 0; s.h.to = 0; }
    at(90, () => { for (const s of S) { s.m.w = 26; s.m.to = 1; } });
    at(240, () => { for (const s of S) { s.c.w = 22; s.c.z = 1; s.c.to = 1; } });
    at(580, () => { faceOp.w = 30; faceOp.to = 1; });
    at(900, () => { mode = 'shut'; });
    tk.wake();
  }
  function land() {
    if (mode === 'opening') jumpTo(true);
    else if (mode === 'closing') jumpTo(false);
  }
  again.addEventListener('click', () => {
    const toOpen = mode === 'shut' || mode === 'closing';
    if (still.matches) { jumpTo(toOpen); return; }
    if (toOpen) open(); else close();
  });

  // ---- the quiet piece's parts
  function setMore(on) {
    osEl.classList.toggle('is-more', on);
    more.setAttribute('aria-expanded', String(on));
    more.textContent = on ? 'Hide the parts' : `Show the ${G.os.length} parts`;
  }
  more.addEventListener('click', () => setMore(!osEl.classList.contains('is-more')));

  // ---- a piece lifts a little under the pointer
  for (const s of S) {
    s.el.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && mode === 'open' && !still.matches) { s.h.to = -3; tk.wake(); } });
    s.el.addEventListener('pointerleave', () => { s.h.to = 0; tk.wake(); });
  }

  // ---- start
  measure();
  if ('ResizeObserver' in window) new ResizeObserver(() => { measure(); draw(); }).observe(block);
  jumpTo(still.matches);
  inView(block, (on) => {
    if (!on) { land(); return; }
    if (seen) return;
    seen = true;
    if (mode !== 'shut') return;
    if (still.matches || held(root)) jumpTo(true); else open();
  }, .6);
  still.addEventListener?.('change', () => { if (still.matches) jumpTo(mode !== 'shut' && mode !== 'closing'); });
}
