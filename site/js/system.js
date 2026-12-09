// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// System Data, explained (css/system.css). It plays by itself when the block comes into view: the grey System Data
// segment of Storage settings' bar lifts out, grows into one grey block that says "System Data, 114.7 GB", and
// breaks into its nine named parts, each with its mark and its size, each as large as its size. Caches and logs
// holds the page's orange, the part one press frees.
//
// Every name, figure and line is sample.js's (CAUSES, SYSTEM, GO, MAP, USED, DISK); this script writes them into the
// markup again from there.
//
// The play (ms from the moment the block is in view, on the loop's clock):
//   120    the grey rises out of its slot in the bar at its own size (the slot stays, dim)
//   460    it grows into the block (one spring, about 0.9 s); its words come up as it lands
//   1300   the block gathers: seams show along the cuts and it draws in a little
//   1650   it breaks: the face lets go, the block gives outward once, each part springs to its place with its gap,
//          largest first, 17 ms apart
//   1850   each part takes its tone; 2000 its mark, name and size settle in; 2200 the orange part grows; the sum shows
// Everything is in place by 2.9 s. When the section has left the view and comes back, it plays again.
// The closed block is the open one with every gap taken out: each part is moved and scaled onto its share of it.
// Optional: pointing at or pressing a part rings it and shows its one line in a small card beside it.
// Reduced motion: the parts stand open from the start; a press shows the line at once.

import { CAUSES, SYSTEM, MAP, GO, USED, DISK, FREE } from './sample.js';
import { Spring, ticker, inView, still } from './motion.js';

const root = document.getElementById('system-demo');
if (root) init(root);

function init(root) {
  const q = (s, el = root) => el.querySelector(s);
  const block = q('.sy-block'), face = q('.sy-face'), note = q('.sy-note'), seg = q('.sy-bar-sd');
  const parts = CAUSES.map((c) => q(`.sy-p[data-k="${c.id}"]`));
  if (!block || !face || !note || !seg || parts.some((p) => !p)) return;

  // ---- the words and figures, from sample.js
  const f = (v) => `${v.toFixed(1)} GB`;
  const r1 = (v) => Math.round(v * 10) / 10;
  const put = (sel, t, el = root) => { const e = q(sel, el); if (e) e.textContent = t; };
  const sys = MAP.find((b) => b.id === 'system'), files = MAP.find((b) => b.id === 'files'), apps = MAP.find((b) => b.id === 'apps');
  const osItself = r1(sys.gb - SYSTEM);
  put('.sy-bf-u', `${USED.toFixed(1)} of ${DISK.toFixed(1)} GB used`);
  put('.sy-bf-a .sy-bf-v', f(files.gb)); put('.sy-bf-b .sy-bf-v', f(apps.gb)); put('.sy-bf-c .sy-bf-v', f(osItself)); put('.sy-bf-sd .sy-bf-v', f(SYSTEM));
  const grow = (sel, v) => { const e = q(sel); if (e) e.style.flexGrow = String(v); };
  grow('.sy-bar-a', files.gb); grow('.sy-bar-b', apps.gb); grow('.sy-bar-c', osItself); grow('.sy-bar-sd', SYSTEM); grow('.sy-bar-f', FREE);
  put('.sy-face-v', f(SYSTEM)); put('.sy-sum-v', f(SYSTEM));
  CAUSES.forEach((c, i) => { put('.sy-pn', c.name, parts[i]); put('.sy-pv', f(c.gb), parts[i]); });
  put('.sy-go-v', f(GO));
  const line = (c) => (c.todo ? `${c.what} ${c.todo}` : c.what);
  const list = q('.sy-all');
  if (list) {
    list.textContent = '';
    for (const c of CAUSES) {
      const d = document.createElement('div'), t = document.createElement('dt'), e = document.createElement('dd');
      t.textContent = `${c.name}, ${f(c.gb)}`; e.textContent = line(c);
      d.append(t, e); list.append(d);
    }
  }
  const clean = CAUSES.find((c) => c.act === 'clean');
  const goEl = q('.sy-go');

  root.classList.add('sy-js');

  // ---- springs. Per part: c 1 closed, 0 open; m the grey over its tone (1 grey); l its words (1 shown).
  // The face: fly 1 at the segment, 0 on the block; lift the segment's small rise; its words; the block's g scale;
  // the seams; o the orange part's growth.
  const S = parts.map((el, i) => ({
    el, gb: CAUSES[i].gb, mute: q('.sy-mute', el), words: q('.sy-in', el),
    c: new Spring(1), m: new Spring(1), l: new Spring(0), shut: { x: 0, y: 0, sx: 1, sy: 1 }, tf: '',
  }));
  const fly = new Spring(1, 7, 1), lift = new Spring(0, 30, .7), faceOp = new Spring(0), words = new Spring(0, 24, 1);
  const g = new Spring(1), seamOp = new Spring(0), o = new Spring(0, 20, .75);
  const seams = document.createElement('div');
  face.prepend(seams);
  const faceWords = [...face.querySelectorAll(':scope > span')];
  let from = { x: 0, y: 0, sx: 1, sy: 1 }, mode = 'shut';

  // ---- places. Wide: columns of parts (1, 1, 3, 4); narrow: rows (1, 2, 3, 3). Every part as large as its size.
  function rects(W, H, gap) {
    const wide = W >= 600, groups = wide ? [1, 1, 3, 4] : [1, 2, 3, 3];
    const total = CAUSES.reduce((a, c) => a + c.gb, 0);
    const out = [];
    let i = 0, along = 0;
    const L = (wide ? W : H) - gap * (groups.length - 1);
    for (const k of groups) {
      const grp = CAUSES.slice(i, i + k), s = grp.reduce((a, c) => a + c.gb, 0);
      const len = L * s / total, M = (wide ? H : W) - gap * (k - 1);
      let across = 0;
      for (const c of grp) {
        const m = M * c.gb / s;
        out.push(wide ? { x: along, y: across, w: len, h: m } : { x: across, y: along, w: m, h: len });
        across += m + gap;
      }
      along += len + gap;
      i += k;
    }
    return out;
  }
  function measure() {
    const W = block.clientWidth, H = block.clientHeight;
    if (!W || !H) return;
    const gap = parseFloat(getComputedStyle(root.closest('#system') || root).getPropertyValue('--sy-gap')) || 8;
    const R = parseFloat(getComputedStyle(face).borderTopLeftRadius) || 24, cut = 8, e = 1.5;
    const rs = rects(W, H, gap);
    seams.textContent = '';
    rs.forEach((r, i) => {
      const s = S[i], el = s.el;
      Object.assign(el.style, { width: `${r.w.toFixed(2)}px`, height: `${r.h.toFixed(2)}px`, left: `${r.x.toFixed(2)}px`, top: `${r.y.toFixed(2)}px` });
      // its corners: the block's own radius where it meets the block's corners, a small cut elsewhere
      const L0 = r.x < 1, T0 = r.y < 1, R0 = r.x + r.w > W - 1, B0 = r.y + r.h > H - 1;
      el.style.borderRadius = `${L0 && T0 ? R : cut}px ${R0 && T0 ? R : cut}px ${R0 && B0 ? R : cut}px ${L0 && B0 ? R : cut}px`;
      // closed: each inner edge moves half a gap out, so neighbours meet
      const x0 = L0 ? r.x : r.x - gap / 2, x1 = R0 ? r.x + r.w : r.x + r.w + gap / 2;
      const y0 = T0 ? r.y : r.y - gap / 2, y1 = B0 ? r.y + r.h : r.y + r.h + gap / 2;
      s.shut = { x: (x0 + x1) / 2 - (r.x + r.w / 2), y: (y0 + y1) / 2 - (r.y + r.h / 2), sx: (x1 - x0) / r.w, sy: (y1 - y0) / r.h };
      // the seams on the face: the inner edges of the closed block
      const line = (x, y, w, h) => {
        const d = document.createElement('i');
        d.className = 'sy-seam';
        Object.assign(d.style, { left: `${(x + e).toFixed(2)}px`, top: `${(y + e).toFixed(2)}px`, width: `${w}px`, height: `${h}px` });
        seams.append(d);
      };
      if (!R0) line(x1 - .5, y0, 1, y1 - y0);
      if (!B0) line(x0, y1 - .5, x1 - x0, 1);
    });
    face.style.inset = `${-e}px`;
    // Caches and logs: the orange part as large as its share of the part, under its name where the part has room
    if (goEl && clean) {
      const r = rs[CAUSES.indexOf(clean)], band = 34;
      const share = GO / clean.gb, inner = r.w - 12;
      const h = Math.min(share * r.w * r.h / inner, r.h - band - 6);
      goEl.style.height = `${h.toFixed(1)}px`;
    }
    // the face starts on the segment of the bar: where it is, as seen from the block
    const b = block.getBoundingClientRect(), sg = seg.getBoundingClientRect();
    const k = block.offsetWidth ? b.width / block.offsetWidth : 1;   // the block's own scale right now
    from = {
      x: (sg.left + sg.width / 2 - (b.left + b.width / 2)) / k, y: (sg.top + sg.height / 2 - (b.top + b.height / 2)) / k,
      sx: sg.width / W, sy: sg.height / H,
    };
  }

  // ---- the loop
  const springs = () => [fly, lift, faceOp, words, g, seamOp, o, ...S.flatMap((s) => [s.c, s.m, s.l])];
  const tk = ticker(() => {
    let busy = false;
    for (const sp of springs()) if (!sp.step()) busy = true;
    return busy;
  }, draw);
  function draw() {
    for (const s of S) {
      const c = s.c.x, z = s.shut;
      const tf = `translate3d(${(z.x * c).toFixed(2)}px,${(z.y * c).toFixed(2)}px,0)`
        + (c ? ` scale(${(1 + (z.sx - 1) * c).toFixed(4)},${(1 + (z.sy - 1) * c).toFixed(4)})` : '');
      if (tf !== s.tf) { s.el.style.transform = tf; s.tf = tf; }
      s.mute.style.opacity = s.m.x.toFixed(3);
      const l = Math.max(0, Math.min(1, s.l.x));
      s.words.style.opacity = l.toFixed(3);
      s.words.style.transform = l < 1 ? `translate3d(0,${((1 - l) * 8).toFixed(2)}px,0)` : '';
    }
    const t = fly.x;
    face.style.transform = t ? `translate3d(${(from.x * t).toFixed(2)}px,${(from.y * t + lift.x).toFixed(2)}px,0) scale(${(1 + (from.sx - 1) * t).toFixed(4)},${(1 + (from.sy - 1) * t).toFixed(4)})` : '';
    face.style.opacity = faceOp.x.toFixed(3);
    for (const w of faceWords) w.style.opacity = Math.max(0, Math.min(1, words.x)).toFixed(3);
    block.style.transform = g.x !== 1 ? `scale(${g.x.toFixed(4)})` : '';
    seams.style.opacity = seamOp.x.toFixed(3);
    if (goEl) goEl.style.transform = o.x !== 1 ? `scaleY(${Math.max(0, o.x).toFixed(4)})` : '';
  }

  // ---- the states
  function jumpTo(open) {
    tk.clear();
    mode = open ? 'open' : 'shut';
    for (const s of S) { s.c.jump(open ? 0 : 1); s.m.jump(open ? 0 : 1); s.l.jump(open ? 1 : 0); }
    fly.jump(open ? 0 : 1); lift.jump(0); seg.style.opacity = ''; faceOp.jump(0); words.jump(open ? 1 : 0); g.jump(1); seamOp.jump(0); o.jump(open ? 1 : 0);
    root.classList.toggle('is-open', open);
    block.classList.toggle('is-pre', !open);
    if (!open) hideNote();
    draw();
  }
  const at = (ms, fn) => tk.later(ms, fn);
  function play() {
    jumpTo(false);
    measure();
    mode = 'playing';
    // the grey lifts out of the bar and grows into the block
    // first it rises out of its slot at its own size, so the eye finds it; then it grows into the block
    at(120, () => { faceOp.jump(1); seg.style.opacity = '.3'; lift.w = 16; lift.z = .8; lift.to = -26; });
    at(460, () => { lift.w = 9; lift.z = 1; lift.to = 0; fly.to = 0; });
    at(880, () => { words.to = 1; });
    // it gathers, then breaks into its parts
    at(1050, () => { seamOp.w = 12; seamOp.to = 1; g.w = 10; g.z = 1; g.to = .988; });
    const order = [...S].sort((a, b) => b.gb - a.gb);
    for (const s of S) { s.c.w = 17; s.c.z = .6; s.m.w = 12; s.m.z = 1; s.l.w = 22; s.l.z = 1; }
    at(1350, () => { block.classList.remove('is-pre'); faceOp.w = 40; faceOp.to = 0; g.w = 16; g.z = .42; g.to = 1; seg.style.opacity = ''; });
    order.forEach((s, i) => {
      at(1350 + i * 17, () => { s.c.to = 0; });
      at(1500 + i * 17, () => { s.m.to = 0; });
      at(1580 + i * 17, () => { s.l.to = 1; });
    });
    at(1800, () => { o.to = 1; root.classList.add('is-open'); });
    at(1500, () => { seamOp.jump(0); });
    at(2500, () => { mode = 'open'; tour(1700); });
    tk.wake();
  }

  // ---- optional: a part's one line in a small card beside it
  const textOf = Object.fromEntries(CAUSES.map((c) => [c.id, c]));
  let shown = null;
  function showNote(el) {
    const c = textOf[el.dataset.k];
    if (!c) return;
    for (const s of S) s.el.classList.toggle('is-sel', s.el === el);
    shown = el;
    put('.sy-nn', c.name, note); put('.sy-nv', f(c.gb), note); put('.sy-nt', line(c), note);
    // beside the part: under it, over it, to its right or its left, whichever has room inside the block
    const W = block.clientWidth, H = block.clientHeight, nw = note.offsetWidth, nh = note.offsetHeight, pad = 8;
    const r = { x: el.offsetLeft, y: el.offsetTop, w: el.offsetWidth, h: el.offsetHeight };
    const clampX = (x) => Math.max(pad, Math.min(W - nw - pad, x)), clampY = (y) => Math.max(pad, Math.min(H - nh - pad, y));
    // the places that fit inside the block, in order of liking; the first one that is on the screen wins (on a phone
    // the block is taller than the screen, and a card under the fold explains nothing)
    const spots = [];
    if (r.y + r.h + nh + pad <= H) spots.push([clampX(r.x), r.y + r.h + pad]);
    if (r.y - nh - pad >= 0) spots.push([clampX(r.x), r.y - nh - pad]);
    if (r.x + r.w + nw + pad <= W) spots.push([r.x + r.w + pad, clampY(r.y + 16)]);
    if (r.x - nw - pad >= 0) spots.push([r.x - nw - pad, clampY(r.y + 16)]);
    spots.push([clampX(r.x + 16), clampY(r.y + r.h - nh - 16)], [clampX(r.x + 16), clampY(r.y + 16)]);
    const top = block.getBoundingClientRect().top;
    const [x, y] = spots.find((p) => top + p[1] >= 8 && top + p[1] + nh <= innerHeight - 8) || spots[0];
    note.style.left = `${x.toFixed(1)}px`; note.style.top = `${y.toFixed(1)}px`;
    note.classList.add('is-on');
  }
  function hideNote() {
    shown = null;
    note.classList.remove('is-on');
    for (const s of S) s.el.classList.remove('is-sel');
  }
  for (const s of S) {
    s.el.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && mode === 'open') showNote(s.el); });
    s.el.addEventListener('click', () => { if (mode !== 'open') return; if (shown === s.el && !matchMedia('(hover: hover)').matches) hideNote(); else showNote(s.el); });
  }
  block.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') hideNote(); });

  // ---- the tour: once the block is open the card goes from part to part by itself, largest first, so the picture
  // keeps explaining while it is looked at. A pointer on the block or a press takes the card over; the tour goes on
  // after a quiet spell. Not under reduced motion, off screen or in a hidden tab.
  const TOUR = 2800, QUIET = 6000;
  const round = [...S].sort((a, b) => b.gb - a.gb);
  let tourT = 0, turn = 0, hand = false;
  function tour(ms) {
    clearTimeout(tourT);
    tourT = setTimeout(() => {
      if (mode !== 'open' || away || still.matches) return;
      if (!hand && !document.hidden) showNote(round[turn++ % round.length].el);
      tour(TOUR);
    }, ms);
  }
  block.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { hand = true; clearTimeout(tourT); } });
  block.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') { hand = false; tour(QUIET / 2); } });
  block.addEventListener('click', () => { if (matchMedia('(hover: hover)').matches) return; hand = true; clearTimeout(tourT); tourT = setTimeout(() => { hand = false; tour(0); }, QUIET); });

  // ---- start
  measure();
  if ('ResizeObserver' in window) new ResizeObserver(() => { measure(); if (shown) showNote(shown); draw(); }).observe(block);
  let away = true;
  jumpTo(still.matches);
  inView(block, (on) => {
    if (still.matches) { jumpTo(true); return; }
    if (on && away) { away = false; turn = 0; play(); }
    else if (!on) { away = true; clearTimeout(tourT); jumpTo(false); }
  }, .6);
  still.addEventListener?.('change', () => { if (still.matches) jumpTo(true); });
}
