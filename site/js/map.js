// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "Where it all went": the Map, drawn loose on the page (css/map.css). It is the app's idea, not its window: the
// disk's used space as blocks, a bigger block for more space, orange for what Clean frees in one press.
//
// What it shows is the sample Mac of js/sample.js. The page lays the blocks out itself, with the usual squarified
// treemap, as the app does: a block's area follows its size at every level.
//
// Every block that holds no folders has a face, drawn quietly in its own colour, so a visitor finds their own Mac in
// it: the Photos Library is a mosaic of pictures, a film has the film mark, Music a waveform, an app is an app
// tile. The two orange blocks carry the marks of the hero's orange pieces (the same caches, the same 30.7 GB).
//
// How it moves (the app's own rules, docs/DESIGN.md, section 4):
// - Blocks move on a critically damped spring, 38 rad/s. A new target keeps a block's place and speed.
// - A scan is the result building itself. The three parts arrive out of their centres and grow as they are read;
//   what is not read yet is one outlined block that gives way to them; the figure counts what was read. At the end
//   the folders grow into their parts, biggest first, 18 ms apart, and the orange figure rolls up as orange lands.
// - A label shows only on a block within a tenth of its resting size, and only where it fits.
// - The block pointed at is outlined inside its own edge and named on the line under the Map. A press gives.
// - A press opens the part the block is in. Inside an opened part a press opens the folder pressed, when it holds
//   anything, and does nothing otherwise. "The whole disk" and Escape go back.
// The scan plays by itself when the Map comes into view, and again each time it comes back into view, unless the
// visitor has opened a block. Reduced motion: the Map stands.
// Frames run only while something moves; they write transforms, sizes and opacity.

import { MAP, USED, FREE, DISK, GO, gb } from './sample.js';
import { still, setDigits, inView, held, OMEGA, H } from './motion.js';

// ---- the faces: what a block looks like, by its name
// mark: one mark of the sprite in the middle of the block; app: the mark on an app tile; pat: a pattern over the
// block (mosaic, lines, hatch, apps, dots).
const APP = { 'Video Editor': 'film', 'Office': 'folder', 'Photo Studio': 'image', 'Music Maker': 'music', 'Game Launcher': 'cube',
  'Design Suite': 'settings', 'Music Player': 'music', 'Chat': 'cloud' };
const FACE = {
  'Photos Library': { pat: 'mosaic' }, 'Screenshots': { mark: 'image' },
  'Work': { mark: 'folder' }, 'Scans': { mark: 'mp-doc' }, 'Taxes': { mark: 'mp-doc' }, 'Old installers': { mark: 'download' },
  'Trash': { mark: 'trash' }, 'Music': { mark: 'mp-wave' }, 'Desktop': { mark: 'folder' },
  'App caches': { mark: 'caches' }, 'Browser caches': { mark: 'globe' }, 'Logs': { pat: 'lines' },
  'iPhone and iPad backups': { mark: 'phone' }, 'macOS itself': { mark: 'drive' }, 'Mail': { mark: 'mp-mail' },
  'macOS updates': { mark: 'reload' }, 'Messages': { mark: 'mp-bubble' }, 'Tool data in hidden folders': { mark: 'terminal' },
  'Sleep image': { mark: 'mp-moon' }, 'Virtual machines': { mark: 'cube' }, 'Spotlight index': { mark: 'search' },
  '41 more apps': { pat: 'apps' }, 'Music Maker sounds': { mark: 'mp-wave' }, 'Other apps': { mark: 'box' },
};
function faceOf(n, parent) {
  if (!n.name) return { pat: 'dots' };
  if (parent?.name === 'Applications' && APP[n.name]) return { app: APP[n.name] };
  if (parent?.name === 'App data' && APP[n.name]) return { mark: APP[n.name] };
  if (FACE[n.name]) return FACE[n.name];
  if (/\.mov$/.test(n.name)) return { mark: 'film' };
  if (/\.zip$/.test(n.name)) return { mark: 'box' };
  return { pat: 'dots' };
}

const NS = 'http://www.w3.org/2000/svg';
const svg = (tag, at = {}) => { const e = document.createElementNS(NS, tag); for (const k in at) e.setAttribute(k, at[k]); return e; };
const use = (name, cls) => { const s = svg('svg', { class: cls, viewBox: '0 0 24 24', focusable: 'false', 'aria-hidden': 'true' }); s.append(svg('use', { href: `#a-${name}` })); return s; };
let pid = 0;
// a pattern in the Map's own units, as big as the whole frame; the block shows the part of it that it covers
function pattern(kind) {
  const id = `mp-pt${++pid}`, s = svg('svg', { class: `mp-pat mp-pat-${kind}`, focusable: 'false', 'aria-hidden': 'true' });
  let p;
  if (kind === 'mosaic') {
    // a wall of small pictures, a few with a hill and a sun; tones from a fixed seed, so every visit is the same
    const T = 26, C = 7, R = 5;
    p = svg('pattern', { id, width: T * C, height: T * R, patternUnits: 'userSpaceOnUse' });
    let seed = 11;
    const rnd = () => ((seed = (seed * 9301 + 49297) % 233280) / 233280);
    for (let r = 0; r < R; r++) for (let c = 0; c < C; c++) {
      const x = c * T, y = r * T, w = T - 3;
      p.append(svg('rect', { x, y, width: w, height: w, rx: 3.5, fill: 'currentColor', opacity: (0.08 + rnd() * 0.14).toFixed(3) }));
      const k = rnd();
      if (k < 0.34) p.append(svg('path', { d: `M${x + 3} ${y + w - 3}L${x + 9} ${y + w - 10}L${x + 13} ${y + w - 6}L${x + 16} ${y + w - 9}L${x + w - 3} ${y + w - 3}Z`, fill: 'currentColor', opacity: '.2' }),
        svg('circle', { cx: x + w - 6.5, cy: y + 6.5, r: 2.4, fill: 'currentColor', opacity: '.24' }));
      else if (k < 0.5) p.append(svg('circle', { cx: x + w / 2, cy: y + w / 2 - 1.5, r: 4.5, fill: 'currentColor', opacity: '.16' }),
        svg('path', { d: `M${x + w / 2 - 8} ${y + w}A8 7 0 0 1 ${x + w / 2 + 8} ${y + w}Z`, fill: 'currentColor', opacity: '.16' }));
    }
  } else if (kind === 'lines') {
    p = svg('pattern', { id, width: 150, height: 44, patternUnits: 'userSpaceOnUse' });
    [128, 92, 112, 64].forEach((w, i) => p.append(svg('rect', { x: 0, y: i * 11 + 2, width: w, height: 3.5, rx: 1.75, fill: 'currentColor', opacity: '.26' })));
  } else if (kind === 'hatch') {
    p = svg('pattern', { id, width: 9, height: 9, patternUnits: 'userSpaceOnUse', patternTransform: 'rotate(45)' });
    p.append(svg('rect', { x: 0, y: 0, width: 2.6, height: 9, fill: 'currentColor', opacity: '.17' }));
  } else if (kind === 'apps') {
    p = svg('pattern', { id, width: 24, height: 24, patternUnits: 'userSpaceOnUse' });
    p.append(svg('rect', { x: 0, y: 0, width: 19, height: 19, rx: 5, fill: 'currentColor', opacity: '.2' }));
  } else {
    p = svg('pattern', { id, width: 7, height: 7, patternUnits: 'userSpaceOnUse' });
    p.append(svg('circle', { cx: 2, cy: 2, r: 1.2, fill: 'currentColor', opacity: '.3' }));
  }
  const defs = svg('defs');
  defs.append(p);
  s.append(defs, svg('rect', { width: '100%', height: '100%', fill: `url(#${id})` }));
  return s;
}

const root = document.getElementById('map-demo');
if (root) init(root);

function init(root) {
  const q = (s) => root.querySelector(s);
  const pic = q('.mp-pic');
  if (!pic) return;
  const narrow = matchMedia('(max-width:699.98px)');
  const fine = matchMedia('(hover:hover) and (pointer:fine)');
  const GAP = 3, PAD = 6;
  let W = 1200, Hh = 500;

  // ---- the blocks, nested as the folders are
  const all = [], tops = [], pats = [];
  const blank = () => ({ rest: [0, 0, 0, 0], cur: [0, 0, 0, 0], vel: [0, 0, 0, 0], to: [0, 0, 0, 0], at: 0, shown: false, out: '', kids: [] });
  function make(n, parent, level, cat) {
    const b = { ...blank(), parent, level, cat, name: n.name || '', gb: n.gb, go: !!n.go, id: n.id };
    const el = document.createElement('div');
    el.className = `mp-b c-${cat} l${level}${n.go ? ' is-go' : ''}`;
    b.el = el;
    if (!n.kids) {
      const f = faceOf(n, parent);
      el.classList.add('is-leaf');
      if (f.pat) { const p = pattern(f.pat); pats.push(p); el.append(p); }
      if (f.mark) el.append(use(f.mark, 'mp-mark'));
      if (f.app) { const t = document.createElement('span'); t.className = 'mp-app'; t.append(use(f.app, 'mp-app-g')); el.append(t); }
    }
    if (b.name) {
      const lab = document.createElement('span');
      lab.className = 'mp-lab';
      // a long name of a block without folders may take two lines: split where the two halves are most even
      const w = b.name.split(' ');
      if (!n.kids && w.length > 1) {
        let at = 1, best = Infinity;
        for (let i = 1; i < w.length; i++) { const d = Math.max(w.slice(0, i).join(' ').length, w.slice(i).join(' ').length); if (d < best) { best = d; at = i; } }
        const a = document.createElement('span'); a.className = 'mp-n1'; a.textContent = w.slice(0, at).join(' ');
        lab.append(a, ` ${w.slice(at).join(' ')}`);
        b.split = true;
      } else lab.append(b.name);
      b.size = document.createElement('b');
      b.size.textContent = gb(b.gb);
      lab.append(b.size);
      el.append(lab);
      b.lab = lab;
    }
    (parent ? parent.el : pic).append(el);
    all.push(b);
    if (parent) parent.kids.push(b); else tops.push(b);
    (n.kids || []).forEach((k) => make(k, b, level + 1, cat));
    return b;
  }
  MAP.forEach((n) => make(n, null, 1, n.id));
  const gos = all.filter((b) => b.go);
  const unread = { ...blank(), level: 1, name: 'Not read yet' };
  unread.el = document.createElement('div');
  unread.el.className = 'mp-b mp-unread is-gone';
  { const lab = document.createElement('span'); lab.className = 'mp-lab'; lab.append(unread.name); unread.size = document.createElement('b'); lab.append(unread.size); unread.el.append(lab); unread.lab = lab; }
  pic.append(unread.el);

  // ---- the layout: a squarified treemap of [key, value] in a box; returns key -> [x, y, w, h]
  function squarify(items, bw, bh) {
    const total = items.reduce((s, i) => s + i[1], 0), out = new Map();
    let x = 0, y = 0, w = bw + GAP, h = bh + GAP;
    let rest = items.filter((i) => i[1] > 0).map((i) => [i[0], (i[1] / total) * w * h]);
    const worst = (row, sum, side) => {
      let mx = 0, mn = Infinity;
      for (const r of row) { mx = Math.max(mx, r[1]); mn = Math.min(mn, r[1]); }
      return Math.max((side * side * mx) / (sum * sum), (sum * sum) / (side * side * mn));
    };
    while (rest.length) {
      const side = Math.min(w, h);
      let row = [rest[0]], sum = rest[0][1], k = 1;
      while (k < rest.length) {
        const nr = [...row, rest[k]], ns = sum + rest[k][1];
        if (worst(nr, ns, side) <= worst(row, sum, side)) { row = nr; sum = ns; k++; } else break;
      }
      if (w >= h) {
        const cw = sum / h; let yy = y;
        for (const r of row) { const hh = r[1] / cw; out.set(r[0], [x, yy, Math.max(0, cw - GAP), Math.max(0, hh - GAP)]); yy += hh; }
        x += cw; w -= cw;
      } else {
        const ch = sum / w; let xx = x;
        for (const r of row) { const ww = r[1] / ch; out.set(r[0], [xx, y, Math.max(0, ww - GAP), Math.max(0, ch - GAP)]); xx += ww; }
        y += ch; h -= ch;
      }
      rest = rest.slice(k);
    }
    return out;
  }
  // a label needs this much room (in the frame's units); a block's folders start under its label's band
  // (never less than the label's own measured height: below a certain width the label's type stops shrinking)
  const band = (b) => Math.max(b.level === 1 ? 54 : 48, (b.lh || 0) + 14);
  // a label fits where the block is as wide as its words (measured, in units) and as tall as its lines: 1 when it
  // fits on one line of name, 2 when it fits only with its name on two lines, 0 when it does not fit
  const roomy = (b, w, h) => {
    if (!b.name) return 0;
    if (w >= (b.lw || 92) + 20 && h >= Math.max(b.go ? 58 : 46, (b.lh || 0) + 12)) return 1;
    if (b.split && w >= b.lw2 + 20 && h >= Math.max(b.go ? 76 : 64, (b.lh2 || 0) + 12)) return 2;
    return 0;
  };
  function measure() {
    const u = pic.getBoundingClientRect().width / W;
    if (!(u > 0)) return;
    for (const b of [...all, unread]) {
      if (!b.lab) continue;
      const two = b.el.classList.contains('is-two');
      b.el.classList.remove('is-two');
      let r = b.lab.getBoundingClientRect();
      b.lw = r.width / u; b.lh = (r.height + b.lab.offsetTop) / u;
      if (b.split) { b.el.classList.add('is-two'); r = b.lab.getBoundingClientRect(); b.lw2 = r.width / u; b.lh2 = (r.height + b.lab.offsetTop) / u; }
      b.el.classList.toggle('is-two', two);
    }
  }
  // lays a block's folders out in a room of w by h; put(kid, rect) receives each one, nested ones too
  function nest(b, w, h, put) {
    if (!b.kids.length) return;
    const top = roomy(b, w, h) ? band(b) : PAD;
    const at = squarify(b.kids.map((k) => [k, k.gb]).sort((p, r) => r[1] - p[1]), Math.max(0, w - 2 * PAD), Math.max(0, h - top - PAD));
    for (const k of b.kids) { const r = at.get(k); const rr = [r[0] + PAD, r[1] + top, r[2], r[3]]; put(k, rr); nest(k, rr[2], rr[3], put); }
  }
  // the design width: 1200 units on a wide page, fewer on a middle one so the type keeps its size, 360 on a phone
  const designW = () => (narrow.matches ? 360 : Math.round(Math.min(1200, Math.max(800, pic.parentElement.clientWidth / 0.9))));
  function layout() {
    W = designW(); Hh = narrow.matches ? 540 : 500;
    pic.style.setProperty('--mw', W); pic.style.setProperty('--mh', Hh);
    for (const p of pats) p.setAttribute('viewBox', `0 0 ${W} ${Hh}`);
    measure();
    const at = squarify(tops.map((t) => [t, t.gb]), W, Hh);
    for (const t of tops) { t.rest = at.get(t); nest(t, t.rest[2], t.rest[3], (k, r) => { k.rest = r; }); }
  }
  // where every block stands with `zoom` opened (null: the whole disk), and which blocks step away
  function targets(zoom) {
    const to = new Map(), away = new Set();
    for (const b of all) to.set(b, b.rest);
    if (!zoom) return { to, away };
    const chain = [];
    for (let b = zoom; b; b = b.parent) chain.unshift(b);
    for (const t of tops) if (t !== chain[0]) away.add(t);
    chain.forEach((a, i) => {
      to.set(a, [0, 0, W, Hh]);
      nest(a, W, Hh, (k, r) => to.set(k, r));
      if (i < chain.length - 1) for (const k of a.kids) if (k !== chain[i + 1]) away.add(k);
    });
    return { to, away };
  }

  const place = (b) => {
    const [x, y, w, h] = b.cur;
    const out = `${x.toFixed(2)},${y.toFixed(2)},${w.toFixed(2)},${h.toFixed(2)}`;
    if (out === b.out) return;
    b.out = out;
    const s = b.el.style;
    s.transform = `translate(calc(var(--u) * ${x.toFixed(2)}),calc(var(--u) * ${y.toFixed(2)}))`;
    s.width = `calc(var(--u) * ${Math.max(0, w).toFixed(2)})`;
    s.height = `calc(var(--u) * ${Math.max(0, h).toFixed(2)})`;
  };
  const centre = (r) => [r[0] + r[2] / 2, r[1] + r[3] / 2, 0, 0];
  const jump = (b, r) => { b.cur = r.slice(); b.to = r.slice(); b.vel = [0, 0, 0, 0]; place(b); };
  const show = (b, on) => { b.shown = on; b.el.classList.toggle('is-gone', !on); };
  // a label shows only within a tenth of the block's resting size, and only where it fits
  const bare = (b) => {
    const [, , w, h] = b.cur, [, , tw, th] = b.to;
    const near = tw > 0 && th > 0 && Math.abs(w - tw) <= 0.1 * tw && Math.abs(h - th) <= 0.1 * th;
    const r = roomy(b, tw, th);
    b.el.classList.toggle('is-bare', !(near && r));
    if (r) b.el.classList.toggle('is-two', r === 2);
  };

  // ---- the spring, and one clock for it and the film's events
  const moving = new Set();
  let raf = 0, last = 0, acc = 0, clock = 0, events = [];
  const go = (b, to, at = 0) => { b.to = to.slice(); b.at = clock + at; moving.add(b); wake(); };
  function step(b) {
    let rest = true;
    for (let i = 0; i < 4; i++) {
      b.vel[i] += (OMEGA * OMEGA * (b.to[i] - b.cur[i]) - 2 * OMEGA * b.vel[i]) * H;
      b.cur[i] += b.vel[i] * H;
      if (Math.abs(b.to[i] - b.cur[i]) > 0.05 || Math.abs(b.vel[i]) > 1) rest = false;
    }
    return rest;
  }
  const later = (ms, fn) => { events.push([clock + ms, fn]); events.sort((a, b) => a[0] - b[0]); wake(); };
  let visible = true;
  function frame(now) {
    raf = 0;
    if (!visible || document.hidden) return;   // off screen or in a hidden tab: no frames; wake() resumes
    acc += Math.min(0.05, Math.max(0, (now - last) / 1000));
    last = Math.max(last, now);
    while (acc >= H) {
      acc -= H; clock += H * 1000;
      while (events.length && events[0][0] <= clock) events.shift()[1]();
      for (const b of moving) {
        if (clock < b.at) continue;
        if (step(b)) { b.cur = b.to.slice(); b.vel = [0, 0, 0, 0]; moving.delete(b); if (b.leaving) { b.leaving = false; show(b, false); } }
      }
    }
    for (const b of all) { place(b); bare(b); }
    place(unread); bare(unread);
    if (moving.size || events.length) raf = requestAnimationFrame(frame);
  }
  function wake() { if (!raf && visible && !document.hidden) { last = performance.now(); acc = 0; raf = requestAnimationFrame(frame); } }
  document.addEventListener('visibilitychange', wake);

  // ---- what stands around the Map
  const readN = q('.mp-n'), goN = q('.mp-g'), readCap = q('.mp-fig .mp-cap'), detail = q('.mp-detail'), whole = q('.mp-whole'), live = q('.mp-live');
  const keys = [...root.querySelectorAll('.mp-key')], topOf = (k) => tops.find((t) => t.id === k.dataset.b), keyOf = (t) => keys.find((k) => k.dataset.b === t.id);
  const capRest = readCap.textContent;
  const off = (b) => b.getAttribute('aria-disabled') === 'true';
  // a button that is off keeps the keyboard's focus: it is marked off and ignores the press
  const enable = (on) => { for (const b of keys) b.setAttribute('aria-disabled', on ? 'false' : 'true'); };
  const keySize = (t, v) => { const k = keyOf(t); if (k) k.querySelector('.mp-sz').textContent = gb(v); };

  // ---- the states
  let state = 'idle', zoom = null;   // idle (before the scan), film, rest; zoom: the block that is opened
  let over = false;                  // a pointer is on the Map
  const topIn = (b) => { while (b?.parent) b = b.parent; return b; };
  function arrange(instant) {        // the resting Map, whole or opened on one block
    whole.hidden = !zoom;
    const t0 = topIn(zoom);
    keys.forEach((k) => k.setAttribute('aria-pressed', t0 && keyOf(t0) === k ? 'true' : 'false'));
    const { to, away } = targets(zoom);
    for (const b of all) {
      b.el.classList.toggle('is-away', away.has(b));
      if (instant || still.matches) jump(b, to.get(b)); else go(b, to.get(b));
    }
    if (instant || still.matches) for (const b of all) bare(b);
    hint();
    wake();
  }
  function restAll() {
    events = []; moving.clear();
    for (const b of all) { b.leaving = false; show(b, true); b.el.classList.remove('is-sheen'); if (b.size) b.size.textContent = gb(b.gb); }
    show(unread, false);
    state = 'rest';
    root.classList.remove('is-scanning');
    setDigits(readN, USED, { instant: true });
    setDigits(goN, GO, { instant: true });
    readCap.textContent = capRest;
    keys.forEach((k) => { k.classList.remove('is-wait'); keySize(topOf(k), topOf(k).gb); });
    enable(true);
    arrange(true);
  }
  function first() {
    events = []; moving.clear();
    state = 'idle'; zoom = null; whole.hidden = true;
    for (const b of all) { b.leaving = false; b.el.classList.remove('is-away', 'is-sheen'); jump(b, b.parent ? centre(b.rest) : [W / 2, Hh / 2, 0, 0]); show(b, false); if (b.size) b.size.textContent = gb(b.gb); }
    jump(unread, [0, 0, W, Hh]); show(unread, false);
    root.classList.add('is-scanning');
    setDigits(readN, 0, { instant: true });
    setDigits(goN, 0, { instant: true });
    readCap.textContent = 'read so far';
    keys.forEach((k) => { k.classList.add('is-wait'); k.setAttribute('aria-pressed', 'false'); });
    enable(false);
    point(null);
  }

  // ---- the film of a scan: each part is read over its own stretch of the walk
  const N = 13, EVERY = 110;   // the whole Map, with its orange, stands inside three seconds
  const SPAN = { system: [0, 0.45], apps: [0.08, 0.62], files: [0.16, 1] };
  const readAt = (t, p) => { const [a, b] = SPAN[t.id]; return t.gb * Math.min(1, Math.max(0, (p - a) / (b - a))); };
  function film() {
    first();
    state = 'film';
    for (let k = 1; k <= N; k++) {
      later(260 + k * EVERY, () => {
        const p = k / N;
        const got = tops.map((t) => [t, readAt(t, p)]);
        const sum = got.reduce((s, g) => s + g[1], 0), left = Math.max(0, USED - sum);
        const at = squarify([...got, [unread, left]], W, Hh);
        // arrivals grow out of their centres, biggest first, 18 ms apart
        const fresh = got.filter(([t, v]) => v > 0 && !t.shown).sort((x, y) => y[1] - x[1]);
        got.forEach(([t, v]) => {
          const r = at.get(t);
          if (!r) return;
          if (!t.shown) { jump(t, centre(r)); show(t, true); go(t, r, Math.min(140, 18 * fresh.findIndex((f) => f[0] === t))); keyOf(t)?.classList.remove('is-wait'); }
          else go(t, r);
          t.size.textContent = gb(+v.toFixed(1));
          keySize(t, +v.toFixed(1));
        });
        const u = at.get(unread);
        if (u) { if (!unread.shown) { jump(unread, u); show(unread, true); } else go(unread, u); unread.size.textContent = gb(+left.toFixed(1)); moving.add(unread); }
        else if (unread.shown) { unread.leaving = true; go(unread, centre(unread.cur)); }
        setDigits(readN, +sum.toFixed(1));
      });
    }
    // the end: the folders grow into their parts, the outline leaves, orange lands and its figure rolls up
    const END = 260 + N * EVERY + 300;
    later(END, () => {
      tops.forEach((t) => { go(t, t.rest); t.size.textContent = gb(t.gb); keySize(t, t.gb); });
      if (unread.shown) { unread.leaving = true; go(unread, centre(unread.cur)); moving.add(unread); }
      let i = 0;
      const area = (b) => b.rest[2] * b.rest[3];
      const grow = (b, at) => { jump(b, centre(b.rest)); show(b, true); go(b, b.rest, at); b.kids.slice().sort((x, y) => area(y) - area(x)).forEach((k, j) => grow(k, at + 70 + Math.min(140, 18 * j))); };
      tops.forEach((t) => t.kids.slice().sort((x, y) => area(y) - area(x)).forEach((k) => grow(k, Math.min(140, 18 * i++))));
      setDigits(readN, USED, { last: true });
      setDigits(goN, GO, { last: true });   // the orange figure shows only now, with its value
      readCap.textContent = capRest;
      root.classList.remove('is-scanning');
      state = 'rest';
      enable(true);
      hint();
    });
    later(END + 420, () => gos.forEach((b) => b.el.classList.add('is-sheen')));
    later(END + 1500, () => { turn = 0; tour(0); });
  }
  for (const b of gos) b.el.addEventListener('animationend', () => b.el.classList.remove('is-sheen'));

  // ---- the pointer: the block pointed at is outlined and named under the Map
  let hot = null;
  function hint() {
    if (hot) return;
    detail.classList.remove('is-on');
    detail.textContent = !zoom
      ? 'Press a block to open it.'
      : zoom.kids.some((k) => k.kids.length)
        ? 'Press a folder to open it.'
        : (fine.matches ? 'Point at a block to name it.' : `${zoom.name}, ${gb(zoom.gb)}.`);
  }
  function point(b) {
    if (b === hot) return;
    hot?.el.classList.remove('is-hot');
    hot = b;
    if (!b) { hint(); return; }
    detail.classList.add('is-on');
    b.el.classList.add('is-hot');
    const sw = document.createElement('i'); sw.className = `mp-sw c-${b.cat}${b.go ? ' is-go' : ''}`;
    const nm = document.createElement('b'); nm.textContent = b.name;
    const where = document.createElement('span'); where.textContent = b.go ? 'Clean frees it in one press' : b.level === 1 ? '' : `in ${b.parent.name}`;
    const sz = document.createElement('em'); sz.textContent = b.size.textContent;
    detail.replaceChildren(sw, nm, sz, where);
  }
  const named = (el) => { let b = all.find((x) => x.el === el); while (b && !b.name) b = b.parent; return b || null; };

  // ---- the tour: while the whole disk rests, one block after another is outlined and named under the Map by
  // itself, the orange ones first, then the largest. A pointer on the Map, a press or an opened part takes it over;
  // the tour goes on after a quiet spell. Not under reduced motion, off screen or in a hidden tab.
  const TOUR = 2600, QUIET = 3500;
  const round = [...gos, ...all.filter((b) => b.name && b.level >= 2 && !b.go).sort((x, y) => y.gb - x.gb).slice(0, 7)];
  let tourT = 0, turn = 0, toured = null;
  function tour(ms) {
    clearTimeout(tourT);
    tourT = setTimeout(() => {
      if (!visible || still.matches) return;
      if (state === 'rest' && !zoom && !over && !document.hidden && !held(root) && (!hot || hot === toured)) {
        toured = round[turn++ % round.length];
        point(toured);
        if (toured.go) toured.el.classList.add('is-sheen');
      }
      tour(TOUR);
    }, ms);
  }
  const untour = () => { clearTimeout(tourT); if (toured && hot === toured) point(null); toured = null; };
  const under = (e) => { const el = e.target.closest?.('.mp-b'); return el && el !== unread.el && !el.classList.contains('is-away') ? named(el) : null; };
  pic.addEventListener('pointermove', (e) => { if (state === 'rest' && e.pointerType === 'mouse') point(under(e)); });
  pic.addEventListener('pointerleave', () => { point(null); toured = null; tour(QUIET); });
  pic.addEventListener('pointerdown', (e) => {
    if (state !== 'rest') return;
    toured = null; tour(QUIET * 2);
    const b = under(e);
    point(b);
    if (!b || still.matches) return;
    const t = target(b) || b;
    t.el.classList.add('is-press');
    setTimeout(() => t.el.classList.remove('is-press'), 140);
  });
  // what a press on b opens: its part on the whole disk; inside an opened block, the folder of it that b is in,
  // when that folder holds anything; nothing otherwise
  function target(b) {
    if (!zoom) return topIn(b);
    let c = b;
    while (c && c.parent !== zoom) c = c.parent;
    return c && c.kids.length ? c : null;
  }
  function open(b, said) {
    zoom = b; hot?.el.classList.remove('is-hot'); hot = null; arrange();
    if (said) live.textContent = b ? `${b.name} opened, ${gb(b.gb)}.` : 'The whole disk.';
  }
  pic.addEventListener('click', (e) => {
    if (state !== 'rest') return;
    const b = under(e);
    const t = b && target(b);
    if (t) open(t, true);
    // on a touch screen nothing points: the block pressed stays named after its part opens
    if (t && !fine.matches) point(b);
  });
  keys.forEach((k) => k.addEventListener('click', () => {
    if (off(k) || state !== 'rest') return;
    const t = topOf(k);
    open(zoom === t ? null : t, true);
  }));
  whole.addEventListener('click', () => {
    if (!zoom) return;
    const back = root.contains(document.activeElement) && document.activeElement === whole;
    open(null, true);
    if (back) keys[0].focus();
  });
  // Escape goes back one level: while the keyboard is in the section, or while the pointer is over the Map
  pic.addEventListener('pointerenter', () => { over = true; });
  pic.addEventListener('pointerleave', () => { over = false; });
  document.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape' || !zoom || state !== 'rest' || !(over || root.contains(document.activeElement))) return;
    const back = document.activeElement === whole;
    open(zoom.parent || null, true);
    if (!zoom && back) keys[0].focus();
  });
  pic.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') root.classList.add('is-pointing'); });
  fine.addEventListener?.('change', hint);

  // ---- start
  root.classList.add('mp-js');
  layout();
  let played = false;
  if (still.matches) restAll();
  else first();
  inView(pic, (on) => {
    visible = on;
    if (on) { if (!played && !still.matches && !held(root)) { played = true; film(); } wake(); }
    else { untour(); if (state === 'film') restAll(); if (!zoom && !held(root)) played = false; }
  }, 0.4);
  narrow.addEventListener('change', () => { zoom = null; layout(); restAll(); });
  // a new page width that changes the design width lays the Map out again where it stands
  if ('ResizeObserver' in window) new ResizeObserver(() => {
    if (narrow.matches || designW() === W) return;
    if (state === 'film') { layout(); restAll(); } else { layout(); if (state === 'rest') arrange(true); else first(); }
  }).observe(pic.parentElement);
  // the labels are measured in the page's font: lay the Map out again once it has loaded
  document.fonts?.ready.then(() => { if (state === 'film') { measure(); return; } layout(); if (state === 'rest') arrange(true); else first(); });
  still.addEventListener('change', () => { if (still.matches) { zoom = null; restAll(); } });
}
