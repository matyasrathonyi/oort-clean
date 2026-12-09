// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// System Data, explained (css/system.css). Beside what Storage settings shows (one grey bar), one grey block breaks
// into three pieces: what oort clean frees, what is yours to do, what macOS looks after. A piece is a picture: its
// name, its size and one mark. The sentence of the part that is pointed at, pressed or reached by keyboard shows in
// one note under the block, with a caret at that part.
//
// The words and figures are sample.js's CAUSES (the app's own names and sentences) and its MAP (the split of
// Caches and logs, and the disk for the bar); this script writes them into the markup again from there.
//
// The opening, once, when the block is first seen (ms on the loop's clock):
//   0      the block gathers: its seams show along the cuts and it draws in a little, as if taking the strain
//   620    it breaks: the face lets go, the block gives outward once, and each piece springs to its place with its
//          gap, largest first, 17 ms apart, with a little give
//   900    each piece takes its own tone, in the same order
//   1120   each piece's name, size and mark settle in; the sum over the block counts up piece by piece; the note
//          comes in, on Caches and logs
//   1400   the orange part, what one press frees, grows out of the left of Caches and logs
// "Close it" runs it back. A press on "macOS looks after these" splits it into its five parts (css transitions).
// The closed block is the open one with every gap taken out, centred on the same place: each piece is moved and
// scaled onto its share of it, so the face fits exactly over the pieces at every width.
// Off screen mid-run, the run lands at once. Reduced motion: the block stands open; a press lands at once.

import { CAUSES, SYSTEM, MAP, FREE, USED, DISK } from './sample.js';
import { Spring, ticker, inView, still, setDigits, held } from './motion.js';

const root = document.getElementById('system-demo');
if (root) init(root);

function init(root) {
  const q = (s, el = root) => el.querySelector(s);
  const block = q('.sy-block'), face = q('.sy-face'), again = q('.sy-again'), sumN = q('.sy-sum-n');
  const note = q('.sy-note'), caret = q('.sy-caret'), osEl = q('.sy-p-os'), osFace = q('.sy-os-face');
  const P = ['clean', 'you', 'os'].map((k) => q(`.sy-p-${k}`));
  if (!block || !face || !again || !sumN || !note || !caret || !osEl || !osFace || P.some((x) => !x)) return;

  // ---- the words and figures, from sample.js
  const f = (v) => `${v.toFixed(1)} GB`;
  const r1 = (v) => Math.round(v * 10) / 10;
  const sum = (l) => r1(l.reduce((a, c) => a + c.gb, 0));
  const clean = CAUSES.find((c) => c.act === 'clean');
  const you = CAUSES.filter((c) => c.act === 'you');
  const os = CAUSES.filter((c) => c.act === 'macos' || c.act === 'none');
  const size = { clean: clean.gb, you: sum(you), os: sum(os) };
  const sys = MAP.find((b) => b.id === 'system');
  const ck = sys.kids.find((k) => k.name === clean.name)?.kids || [];
  const go = sum(ck.filter((k) => k.go)), restKids = ck.filter((k) => !k.go), rest = sum(restKids);
  const put = (sel, t, el = root) => { const e = q(sel, el); if (e) e.textContent = t; };
  const grow = (sel, v) => { const e = q(sel); if (e) e.style.flexGrow = String(v); };

  put('.sy-face-v', f(SYSTEM));
  // the bar of Storage settings: your files, apps, macOS itself, System Data, free
  const osItself = r1(sys.gb - SYSTEM);
  grow('.sy-bar-a', MAP.find((b) => b.id === 'files').gb); grow('.sy-bar-b', MAP.find((b) => b.id === 'apps').gb);
  grow('.sy-bar-c', osItself); grow('.sy-bar-sd', SYSTEM); grow('.sy-bar-f', FREE);
  put('.sy-bf-u', `${USED.toFixed(1)} of ${DISK.toFixed(1)} GB used`);
  put('.sy-bf-a .sy-bf-v', f(MAP.find((b) => b.id === 'files').gb)); put('.sy-bf-b .sy-bf-v', f(MAP.find((b) => b.id === 'apps').gb));
  put('.sy-bf-c .sy-bf-v', f(osItself)); put('.sy-bf-sd .sy-bf-v', f(SYSTEM));
  put('.sy-pn', clean.name, P[0]); put('.sy-pv', f(clean.gb), P[0]); put('.sy-go-v', f(go));
  grow('.sy-go', go); grow('.sy-rest', rest);
  put('.sy-gl-v', f(size.you));
  for (const x of you) { const t = q(`.sy-tile.sy-c-${x.id}`); if (t) { put('.sy-tn', x.name, t); put('.sy-tv', f(x.gb), t); } }
  put('.sy-pv', f(size.os), P[2]);
  put('.sy-os-go', `Show the ${os.length} parts`);
  for (const x of os) { const t = q(`.sy-os-part.sy-c-${x.id}`); if (t) { put('.sy-on', x.name, t); put('.sy-ov', f(x.gb), t); t.style.flexGrow = String(x.gb); } }
  // the top pieces and the tiles are as large as their sizes
  block.style.gridTemplateColumns = `${size.clean}fr ${size.you}fr`;
  const tiles = q('.sy-tiles'), [b0, b1, b2] = you;
  if (tiles && b2) {
    tiles.style.gridTemplateColumns = `${b0.gb}fr ${r1(b1.gb + b2.gb)}fr`;
    tiles.style.gridTemplateRows = `${b1.gb}fr ${b2.gb}fr`;
  }

  // ---- what the note says for each part: [tag, tag look, name, size, sentence]
  const TAG = { you: ['Yours to do', 'is-you'], macos: ['macOS does this by itself', ''], none: ['Normal', 'is-none'] };
  const NOTE = {
    caches: [`oort clean frees ${f(go)}`, 'is-clean', clean.name, clean.gb,
      `${clean.what} ${clean.todo}${restKids.length ? ` The other ${f(rest)} is ${restKids.map((k) => k.name.toLowerCase()).join(' and ')}.` : ''}`],
    os: ['Nothing to do', 'is-none', 'macOS looks after these', size.os,
      `Nothing here needs you. macOS makes and uses these for itself. Press it to see its ${os.length} parts.`],
  };
  for (const x of [...you, ...os]) NOTE[x.id] = [...TAG[x.act], x.name, x.gb, `${x.what} ${x.todo}`];

  root.classList.add('sy-js');
  again.hidden = false;
  note.hidden = false;

  // ---- springs. Per piece: c 1 closed, 0 open; m the grey over its tone (1 grey); l its words (1 shown).
  // The block: g its scale; the face and its seams; o the orange part's growth; k the note's caret (px).
  const S = P.map((el, i) => ({
    el, key: ['clean', 'you', 'os'][i], mute: q('.sy-mute', el), words: q('.sy-hit, .sy-in', el),
    c: new Spring(1), m: new Spring(1), l: new Spring(0), shut: { x: 0, y: 0, sx: 1, sy: 1 }, tf: '',
  }));
  const order = [...S].sort((a, b) => size[b.key] - size[a.key]);   // largest first
  const cum = []; order.reduce((a, s, i) => (cum[i] = r1(a + size[s.key])), 0);
  const g = new Spring(1), faceOp = new Spring(1), seamOp = new Spring(0), o = new Spring(0, 22, .72);
  const k = new Spring(0, 30, .8);
  const goEl = q('.sy-go');
  const seams = document.createElement('div');
  face.prepend(seams);
  let mode = 'shut', seen = false, sel = 'caches';

  // ---- places. The closed block: every gap between tracks taken out, centred in the open block.
  const tracks = (list) => list.split(' ').map(parseFloat).filter((v) => v > 0);
  function measure() {
    const cs = getComputedStyle(block);
    const gap = parseFloat(cs.columnGap) || 0, rgap = parseFloat(cs.rowGap) || 0;
    const cols = tracks(cs.gridTemplateColumns), rows = tracks(cs.gridTemplateRows);
    const ends = (t, gp) => { let a = 0; return t.slice(0, -1).map((w) => (a += w + gp) - gp); };
    const cx = ends(cols, gap), ry = ends(rows, rgap);
    const hx = cx.length * gap / 2, hy = ry.length * rgap / 2;
    const mx = (x) => x - cx.filter((e) => e < x - .5).length * gap + hx;
    const my = (y) => y - ry.filter((e) => e < y - .5).length * rgap + hy;
    // layout boxes, not the drawn ones: the pieces and the block may be moved or scaled right now
    const W = block.offsetWidth - 2 * hx, H = block.offsetHeight - 2 * hy, e = 1.5;
    seams.textContent = '';
    const line = (x, y, w, h) => {
      const d = document.createElement('i');
      d.className = 'sy-seam';
      Object.assign(d.style, { left: `${x}px`, top: `${y}px`, width: `${w}px`, height: `${h}px` });
      seams.append(d);
    };
    for (const s of S) {
      const w = s.el.offsetWidth, h = s.el.offsetHeight, x0 = s.el.offsetLeft, y0 = s.el.offsetTop;
      const X0 = mx(x0), Y0 = my(y0), X1 = mx(x0 + w), Y1 = my(y0 + h);
      s.shut = { x: (X0 + X1) / 2 - (x0 + w / 2), y: (Y0 + Y1) / 2 - (y0 + h / 2), sx: (X1 - X0) / w, sy: (Y1 - Y0) / h };
      if (X1 - hx < W - 1) line(X1 - hx - .5 + e, Y0 - hy + e, 1, Y1 - Y0);
      if (Y1 - hy < H - 1) line(X0 - hx + e, Y1 - hy - .5 + e, X1 - X0, 1);
    }
    // the face reaches 1.5 px past the pieces, so no edge of a piece (or its grey's 1 px bleed) shows along a cut
    face.style.inset = `${hy - e}px ${hx - e}px`;
    aim(true);
  }

  // ---- the loop
  const springs = () => [g, faceOp, seamOp, o, k, ...S.flatMap((s) => [s.c, s.m, s.l])];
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
    block.style.transform = g.x !== 1 ? `scale(${g.x.toFixed(4)})` : '';
    face.style.opacity = faceOp.x.toFixed(3);
    seams.style.opacity = seamOp.x.toFixed(3);
    if (goEl) goEl.style.transform = o.x !== 1 ? `scaleX(${Math.max(0, o.x).toFixed(4)})` : '';
    caret.style.transform = `translate3d(${k.x.toFixed(2)}px,0,0) rotate(45deg)`;
  }

  // ---- the shown part: its ring, its note, the caret under it, and the one keyboard stop of the group
  const targets = () => [...root.querySelectorAll('.sy-t')].filter((t) => !t.closest('[inert]') && getComputedStyle(t).pointerEvents !== 'none');
  const T = (key) => q(`.sy-t[data-k="${key}"]`);
  // the caret's place: the middle of the part, kept inside the note's rounded corners
  function aim(now) {
    const t = T(sel);
    if (!t) return;
    const nr = note.getBoundingClientRect(), tr = t.getBoundingClientRect();
    const pad = 28, x = Math.max(pad, Math.min(nr.width - pad, tr.left + tr.width / 2 - nr.left));
    k.to = x;
    if (now || still.matches) k.jump(x);
    tk.wake();
  }
  function select(key, focus) {
    const t = T(key);
    if (!t) return;
    const was = sel;
    sel = key;
    for (const x of root.querySelectorAll('.sy-t')) { x.classList.toggle('is-sel', x === t); x.tabIndex = x === t ? 0 : -1; }
    if (key !== was || !note.dataset.k) write(key);
    aim(false);
    if (focus) t.focus();
  }
  let swap = 0;
  function write(key) {
    const [tag, look, name, gbv, text] = NOTE[key];
    const fill = () => {
      note.dataset.k = key;
      const tg = q('.sy-tag', note);
      tg.className = `sy-tag ${look}`.trim();
      put('.sy-tag-t', tag, note); put('.sy-nn', name, note); put('.sy-nv', f(gbv), note); put('.sy-nt', text, note);
      note.classList.remove('is-swap');
    };
    clearTimeout(swap);
    if (still.matches || !note.dataset.k) { fill(); return; }
    note.classList.add('is-swap');
    swap = setTimeout(fill, 120);
  }

  // ---- the quiet piece's parts
  function setMore(on) {
    osEl.classList.toggle('is-more', on);
    osFace.setAttribute('aria-expanded', String(on));
    osFace.tabIndex = -1;
  }

  // ---- open and close
  function setState(open) {
    root.classList.toggle('is-shut', !open);
    block.inert = !open;
    again.textContent = open ? 'Close it' : 'Open it';
  }
  function jumpTo(open) {
    tk.clear();
    mode = open ? 'open' : 'shut';
    for (const s of S) { s.c.jump(open ? 0 : 1); s.m.jump(open ? 0 : 1); s.l.jump(open ? 1 : 0); }
    g.jump(1); faceOp.jump(open ? 0 : 1); seamOp.jump(0); o.jump(open ? 1 : 0);
    if (!open) { setMore(false); select('caches'); }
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
    at(1120, () => { setState(true); select(sel); });
    at(1400, () => { o.to = 1; });
    at(1260, () => { seamOp.jump(0); });
    at(1900, () => { mode = 'open'; aim(false); });
    tk.wake();
  }
  function close() {
    tk.clear();
    mode = 'closing';
    setMore(false);
    select('caches');
    setState(false);
    o.to = 0;
    for (const s of S) { s.l.w = 40; s.l.to = 0; }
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

  // ---- the parts: pointing, focus and a press show a part; a press on macOS's face splits it
  for (const t of root.querySelectorAll('.sy-t')) {
    t.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && mode === 'open') select(t.dataset.k); });
    t.addEventListener('focus', () => select(t.dataset.k));
    t.addEventListener('click', () => {
      if (t === osFace) {
        setMore(true);
        const first = q('.sy-os-part');
        // the face goes; the keyboard lands on the first part, which then shows
        if (first) setTimeout(() => select(first.dataset.k, document.activeElement === osFace), still.matches ? 0 : 60);
        return;
      }
      select(t.dataset.k);
    });
  }
  block.addEventListener('keydown', (e) => {
    const list = targets(), i = list.findIndex((t) => t.dataset.k === sel);
    let to = -1;
    if (e.key === 'ArrowRight' || e.key === 'ArrowDown') to = (i + 1) % list.length;
    else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') to = (i - 1 + list.length) % list.length;
    else if (e.key === 'Home') to = 0;
    else if (e.key === 'End') to = list.length - 1;
    if (to < 0) return;
    e.preventDefault();
    select(list[to].dataset.k, true);
  });

  // ---- start
  select('caches');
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
