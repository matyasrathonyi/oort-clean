// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map section: the app's Overview, redrawn live in the window of css/app.css.
//
// What it shows is the app's own sample Mac ("A 256 GB Mac, nearly full", Sources/OortCleanDev/Dummy), and every
// block's place at rest is measured on the app's render of it (2x pixels of overview-dark, origin 560, 274): the
// page lays nothing out at rest. Only while the scan plays are the top blocks laid out here, by the usual squarified
// treemap, which lands on the measured places at the end.
//
// The motion is the app's (docs/DESIGN.md, section 4):
// - Blocks move on a critically damped spring, 38 rad/s: no overshoot, within half a point by 300 ms. A new target
//   keeps a block's position and speed.
// - A scan is the result building itself. The top blocks arrive out of their centres, biggest first, 18 ms apart.
//   The used space not read yet is one outlined block, last in the order, that gives way as the others grow. The
//   headline is what can go so far and rolls up rule by rule; the line under it names the rule read now; a slim
//   track shows how far the scan is. At the end the folders grow into their blocks, the outline leaves, "so far"
//   goes and the buttons wake.
// - A label shows only on a block within 10 percent of its resting size.
// - The block pointed at is outlined inside its own edge and named on the detail line under the Map. Nothing lifts.
//   A press gives by 3 percent.
// - A clean takes the orange away and the Map closes over the room; "Done" puts the sample back.
// The scan plays once, when the window comes into view, and again on "Scan again". Before that the window shows
// the scan's first frame. Reduced motion: no film; the Map stands at rest and a clean lands at once.
// Frames run only while something moves; they write transforms, sizes and opacity.

const root = document.getElementById('map-demo');
if (root) init(root);

function init(root) {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const q = (s) => root.querySelector(s);
  const win = q('.aw'), pic = q('.mp-pic');
  if (!win || !pic) return;

  // ---- the sample Mac's Map, measured on the render: [x0, y0, x1, y1] in 2x pixels, both ends inside the block
  const OX = 560, OY = 274, MW = 632, MH = 383, GAP = 3;
  const TREE = [
    { id: 'f', cat: 'files', name: 'Your files', gb: 112.2, r: [560, 274, 1164, 1039], kids: [
      { name: 'Pictures', gb: 48.9, r: [571, 353, 1153, 643], kids: [
        { name: 'Photos Library.photoslibrary', gb: 44.8, r: [582, 432, 1094, 632] }, { r: [1101, 432, 1142, 632] }] },
      { name: 'Movies', gb: 19.7, r: [571, 650, 928, 837] },
      { name: 'Downloads', gb: 19.4, r: [571, 844, 928, 1028] },
      { name: 'Documents', gb: 15.2, r: [935, 650, 1153, 885], kids: [{ r: [946, 729, 1050, 874] }, { r: [1057, 729, 1142, 865] }] },
      { name: 'Music', gb: 6, r: [935, 892, 1078, 1028] },
      { r: [1085, 892, 1153, 1028] }] },
    { id: 'a', cat: 'apps', name: 'Apps', gb: 50.1, r: [1171, 274, 1514, 868], kids: [
      { name: 'Applications', gb: 27.3, r: [1182, 353, 1503, 624], kids: [
        { r: [1193, 432, 1283, 613] }, { r: [1290, 432, 1408, 539] }, { r: [1290, 546, 1408, 613] },
        { r: [1415, 432, 1492, 523] }, { r: [1415, 530, 1492, 596] }, { r: [1415, 603, 1492, 613] }] },
      { name: 'App data', gb: 13.1, r: [1182, 631, 1364, 857], kids: [
        { r: [1193, 710, 1253, 787] }, { r: [1193, 794, 1253, 846] }, { r: [1260, 710, 1312, 766] },
        { r: [1319, 710, 1353, 766] }, { r: [1260, 773, 1312, 806] }, { r: [1319, 773, 1353, 806] },
        { r: [1260, 813, 1312, 846] }, { r: [1319, 813, 1339, 846] }, { r: [1346, 813, 1353, 846] }] },
      { gb: 7.4, r: [1371, 631, 1503, 802] },
      { gb: 2.3, r: [1371, 809, 1503, 857] }] },
    { id: 's', cat: 'system', name: 'macOS and system', gb: 44.11, after: 39.96, r: [1521, 274, 1823, 868], kids: [
      { name: 'macOS itself', gb: 17.6, r: [1532, 353, 1812, 550] },
      { name: 'Caches', gb: 9.7, after: 5.55, r: [1532, 557, 1700, 734], kids: [
        { r: [1543, 636, 1615, 723] }, { id: 'go', go: true, r: [1622, 636, 1689, 712] }] },
      { r: [1707, 557, 1812, 734] }, { r: [1532, 741, 1628, 857] }, { r: [1635, 741, 1709, 857] },
      { r: [1716, 741, 1812, 796] }, { r: [1716, 803, 1769, 857] }, { r: [1776, 803, 1812, 857] }] },
    { id: 'd', cat: 'dev', name: 'Developer and tools', gb: 26.8, after: 18.5, r: [1171, 875, 1823, 1039], kids: [
      { id: 'dm', gb: 16.4, after: 8.1, mark: true, r: [1182, 954, 1565, 1028] },
      { gb: 9.3, r: [1572, 954, 1786, 1028] },
      { r: [1793, 954, 1812, 1028] }] },
  ];
  const CAN_GO = 12.45, FREE = 9.4, DISK = 245.11, USED = 235.71;
  // what the rules find, in the order they are read: the rule's short name for the line, and its part of what can go
  const RULES = [['app caches', 4.15], ['Xcode build data', 4], ['old iOS device support', 4.3]];

  const gbText = (v) => `${+v.toFixed(2)} GB`;
  const setDigits = (el, v, o) => (el.digitsSet ? el.digitsSet(v, o)
    : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v));

  // ---- the blocks
  const all = [], tops = [], byId = {};
  function make(n, parent, level, cat) {
    const px = parent ? parent.abs[0] : OX, py = parent ? parent.abs[1] : OY;
    const b = {
      parent, level, cat, name: n.name || '', gb: n.gb || 0, after: n.after, go: !!n.go, kids: [],
      abs: n.r, rest: [(n.r[0] - px) / 2, (n.r[1] - py) / 2, (n.r[2] - n.r[0] + 1) / 2, (n.r[3] - n.r[1] + 1) / 2],
      cur: [0, 0, 0, 0], vel: [0, 0, 0, 0], to: [0, 0, 0, 0], at: 0, shown: false, out: '',
    };
    const el = document.createElement('div');
    el.className = `a-b c-${cat} l${level}${n.go ? ' is-go' : ''}`;
    if (b.name || b.gb) {
      const lab = document.createElement('span');
      if (b.name) lab.append(b.name);
      const s = document.createElement('b');
      s.textContent = gbText(b.gb);
      lab.append(s);
      el.append(lab);
      b.size = s;
    }
    if (n.mark) el.append(document.createElement('i'));
    b.el = el;
    (parent ? parent.el : pic).append(el);
    if (n.id) byId[n.id] = b;
    all.push(b);
    if (parent) parent.kids.push(b); else tops.push(b);
    (n.kids || []).forEach((k) => make(k, b, level + 1, cat));
    return b;
  }
  TREE.forEach((n) => make(n, null, 1, n.cat));
  // the outline of what is not read yet
  const unread = { level: 1, kids: [], rest: [0, 0, 0, 0], cur: [0, 0, 0, 0], vel: [0, 0, 0, 0], to: [0, 0, 0, 0], at: 0, shown: false, out: '' };
  unread.el = document.createElement('div');
  unread.el.className = 'a-b a-unread is-gone';
  { const lab = document.createElement('span'); lab.append('Not read yet'); unread.size = document.createElement('b'); lab.append(unread.size); unread.el.append(lab); }
  pic.append(unread.el);

  const place = (b) => {
    const [x, y, w, h] = b.cur;
    const out = `${x.toFixed(2)},${y.toFixed(2)},${w.toFixed(2)},${h.toFixed(2)}`;
    if (out === b.out) return;
    b.out = out;
    const s = b.el.style;
    s.transform = `translate(calc(var(--pt) * ${x.toFixed(2)}),calc(var(--pt) * ${y.toFixed(2)}))`;
    s.width = `calc(var(--pt) * ${Math.max(0, w).toFixed(2)})`;
    s.height = `calc(var(--pt) * ${Math.max(0, h).toFixed(2)})`;
  };
  const centre = (r) => [r[0] + r[2] / 2, r[1] + r[3] / 2, 0, 0];
  const jump = (b, r) => { b.cur = r.slice(); b.to = r.slice(); b.vel = [0, 0, 0, 0]; place(b); };
  const show = (b, on) => { b.shown = on; b.el.classList.toggle('is-gone', !on); };
  // a label shows only within 10 percent of the block's resting size
  const bare = (b) => {
    const [, , w, h] = b.cur, [, , tw, th] = b.to;
    b.el.classList.toggle('is-bare', !(tw > 0 && th > 0 && Math.abs(w - tw) <= .1 * tw && Math.abs(h - th) <= .1 * th));
  };

  // ---- the spring: critically damped, fixed 1/240 s steps
  const OMEGA = 38, H = 1 / 240;
  const moving = new Set();
  let raf = 0, last = 0, acc = 0, clock = 0;
  const go = (b, to, at = 0) => { b.to = to.slice(); b.at = clock + at; moving.add(b); wake(); };
  function step(b) {
    let rest = true;
    for (let i = 0; i < 4; i++) {
      b.vel[i] += (OMEGA * OMEGA * (b.to[i] - b.cur[i]) - 2 * OMEGA * b.vel[i]) * H;
      b.cur[i] += b.vel[i] * H;
      if (Math.abs(b.to[i] - b.cur[i]) > .05 || Math.abs(b.vel[i]) > 1) rest = false;
    }
    return rest;
  }
  // ---- one clock for the springs and the film's events
  let events = [];
  const later = (ms, fn) => { events.push([clock + ms, fn]); events.sort((a, b) => a[0] - b[0]); wake(); };
  function frame(now) {
    acc += Math.min(.05, (now - last) / 1000);
    last = now;
    while (acc >= H) {
      acc -= H;
      clock += H * 1000;
      while (events.length && events[0][0] <= clock) events.shift()[1]();
      for (const b of moving) {
        if (clock < b.at) continue;
        if (step(b)) { b.cur = b.to.slice(); b.vel = [0, 0, 0, 0]; moving.delete(b); if (b.leaving) { b.leaving = false; show(b, false); } }
      }
    }
    for (const b of all) if (moving.has(b) || b.out === '') { place(b); bare(b); }
    place(unread); bare(unread);
    raf = moving.size || events.length ? requestAnimationFrame(frame) : 0;
    if (!raf) for (const b of all) { place(b); bare(b); }
  }
  function wake() { if (!raf) { last = performance.now(); acc = 0; raf = requestAnimationFrame(frame); } }

  // ---- the layout of the top blocks while a scan runs: a squarified treemap of [id, value] in the Map's box
  function squarify(items) {
    const total = items.reduce((s, i) => s + i[1], 0), out = {};
    let x = 0, y = 0, w = MW + GAP, h = MH + GAP;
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
        for (const r of row) { const hh = r[1] / cw; out[r[0]] = [x, yy, cw - GAP, hh - GAP]; yy += hh; }
        x += cw; w -= cw;
      } else {
        const ch = sum / w; let xx = x;
        for (const r of row) { const ww = r[1] / ch; out[r[0]] = [xx, y, ww - GAP, ch - GAP]; xx += ww; }
        y += ch; h -= ch;
      }
      rest = rest.slice(k);
    }
    return out;
  }
  const TOPS = ['f', 'a', 's', 'd'];
  // the resting arrangement for other sizes: your files a column at the left, apps and system a row above developer
  function arrange(v) {
    const W = MW + GAP, Hh = MH + GAP, cw = (W * v.f) / (v.f + v.a + v.s + v.d), rw = W - cw;
    const th = (Hh * (v.a + v.s)) / (v.a + v.s + v.d), aw = (rw * v.a) / (v.a + v.s);
    return { f: [0, 0, cw - GAP, Hh - GAP], a: [cw, 0, aw - GAP, th - GAP], s: [cw + aw, 0, rw - aw - GAP, th - GAP], d: [cw, th, rw - GAP, Hh - th - GAP] };
  }

  // ---- what the header, the sidebar and the rail say
  const fig = q('.mp-fig'), qual = q('.mp-q'), line = q('.mp-line'), title = q('.mp-title'), bar = q('.a-scan > i');
  const readN = q('.mp-n'), again = q('.mp-again'), clean = q('.mp-clean'), junkFig = q('.mp-jf');
  const keys = [...root.querySelectorAll('.mp-key')], keyOf = (id) => keys.find((k) => k.dataset.b === id);
  const keySize = (id, t) => { const k = keyOf(id); if (k) k.querySelector('.mp-sz').textContent = t; };
  let lineT = 0;
  function say(text, instant) {
    clearTimeout(lineT);
    if (instant || still.matches) { line.textContent = text; line.classList.remove('is-out'); return; }
    line.classList.add('is-out');
    lineT = setTimeout(() => { line.textContent = text; line.classList.remove('is-out'); }, 120);
  }
  const scanTo = (k) => { bar.style.transform = `scaleX(${k.toFixed(3)})`; };
  // a button that is off keeps the keyboard's focus: it is marked off and ignores the press
  const enable = (on) => { for (const b of [again, clean]) b.setAttribute('aria-disabled', on ? 'false' : 'true'); };
  const off = (b) => b.getAttribute('aria-disabled') === 'true';

  // ---- the states
  let state = 'idle';   // idle (the scan's first frame), film, rest, freed
  function restAll(freed) {
    events = []; moving.clear();
    for (const b of all) { b.leaving = false; jump(b, b.rest); show(b, true); b.el.classList.remove('is-bare'); if (b.size) b.size.textContent = gbText(b.gb); }
    show(unread, false);
    state = 'rest';
    root.classList.remove('is-looking', 'is-scanning', 'is-freed');
    root.classList.add('is-rest');
    title.textContent = 'Overview'; qual.textContent = 'can go';
    setDigits(fig, CAN_GO, { instant: true }); setDigits(readN, USED, { instant: true });
    say(`${FREE} GB free of ${DISK} GB.`, true);
    junkFig.style.opacity = '';
    clean.textContent = `Clean ${CAN_GO} GB`;
    keys.forEach((k) => k.classList.remove('is-wait'));
    TOPS.forEach((id) => keySize(id, gbText(byId[id].gb)));
    keySize('g', gbText(CAN_GO));
    enable(true);
    if (freed) free(true);
  }
  function first() {
    events = []; moving.clear();
    state = 'idle';
    for (const b of all) { b.leaving = false; jump(b, b.parent ? centre(b.rest) : [MW / 2, MH / 2, 0, 0]); show(b, false); if (b.size) b.size.textContent = gbText(b.gb); }
    jump(unread, [0, 0, MW, MH]); show(unread, false);
    root.classList.remove('is-rest', 'is-freed');
    root.classList.add('is-looking', 'is-scanning');
    title.textContent = 'Overview'; qual.textContent = 'can go so far';
    setDigits(fig, 0, { instant: true }); setDigits(readN, 0, { instant: true });
    say('Reading the disk.', true);
    scanTo(0);
    junkFig.style.opacity = '0';
    clean.textContent = 'Clean';
    keys.forEach((k) => k.classList.add('is-wait'));
    enable(false);
  }

  // ---- the film of a first scan
  const N = 13, EVERY = 1000 / 6;
  // each category is read over its own part of the walk (0 to 1)
  const SPAN = { s: [0, .42], a: [.06, .6], d: [.3, .78], f: [.14, 1] };
  const readAt = (id, p) => { const [a, b] = SPAN[id]; return byId[id].gb * Math.min(1, Math.max(0, (p - a) / (b - a))); };
  function film() {
    first();
    state = 'film';
    let rules = 0, walk = 0;
    const bars = () => scanTo(.6 * walk + .4 * (rules / RULES.length));
    for (let k = 1; k <= N; k++) {
      later(260 + k * EVERY, () => {
        const p = k / N;
        walk = p;
        const got = TOPS.map((id) => [id, readAt(id, p)]);
        const sum = got.reduce((s, g) => s + g[1], 0), left = Math.max(0, 233.21 - sum);
        const at = squarify([...got, ['u', left]]);
        // arrivals grow out of their centres, biggest first, 18 ms apart
        const fresh = got.filter(([id, v]) => v > 0 && !byId[id].shown).sort((x, y) => y[1] - x[1]);
        got.forEach(([id, v]) => {
          const b = byId[id];
          if (!at[id]) return;
          if (!b.shown) { jump(b, centre(at[id])); show(b, true); go(b, at[id], Math.min(140, 18 * fresh.findIndex((f) => f[0] === id))); keyOf(id).classList.remove('is-wait'); }
          else go(b, at[id]);
          b.size.textContent = gbText(+v.toFixed(1));
          keySize(id, gbText(+v.toFixed(1)));
        });
        if (at.u) { if (!unread.shown) { jump(unread, at.u); show(unread, true); } else go(unread, at.u); unread.size.textContent = gbText(+left.toFixed(1)); moving.add(unread); }
        else if (unread.shown) { unread.leaving = true; go(unread, centre(unread.cur)); }
        setDigits(readN, +sum.toFixed(2));
        bars();
      });
    }
    // the rules: the headline rolls up, the line names the rule read now
    let found = 0;
    RULES.forEach(([name, gb], i) => {
      later(260 + 640 + i * 620, () => { say(`Reading ${name}…`); });
      later(260 + 1180 + i * 620, () => {
        found = +(found + gb).toFixed(2);
        rules = i + 1;
        root.classList.remove('is-looking');
        setDigits(fig, found, i === RULES.length - 1 ? { last: true } : undefined);
        keyOf('g').classList.remove('is-wait');
        keySize('g', gbText(found));
        bars();
      });
    });
    // the end: the folders grow into their blocks, the outline leaves, "so far" goes
    later(260 + N * EVERY + 520, () => {
      tops.forEach((b) => { go(b, b.rest); b.size.textContent = gbText(b.gb); keySize(byIdOf(b), gbText(b.gb)); });
      if (unread.shown) { unread.leaving = true; go(unread, centre(unread.cur)); moving.add(unread); }
      let i = 0;
      const grow = (b, at) => { jump(b, centre(b.rest)); show(b, true); go(b, b.rest, at); b.kids.slice().sort((x, y) => y.rest[2] * y.rest[3] - x.rest[2] * x.rest[3]).forEach((k, j) => grow(k, at + 70 + Math.min(140, 18 * j))); };
      tops.forEach((t) => t.kids.slice().sort((x, y) => y.rest[2] * y.rest[3] - x.rest[2] * x.rest[3]).forEach((k) => grow(k, Math.min(140, 18 * i++))));
      setDigits(readN, USED, { last: true });
      scanTo(1);
      qual.textContent = 'can go';
      say(`${FREE} GB free of ${DISK} GB.`);
      junkFig.style.opacity = '';
      clean.textContent = `Clean ${CAN_GO} GB`;
      root.classList.remove('is-scanning');
      root.classList.add('is-rest');
      state = 'rest';
      enable(true);
    });
  }
  const byIdOf = (b) => TOPS.find((id) => byId[id] === b);

  // ---- a clean: the orange leaves, the Map closes over the room; "Done" puts the sample back
  function free(instant) {
    const freed = state !== 'freed';
    state = freed ? 'freed' : 'rest';
    root.classList.toggle('is-freed', freed);
    title.textContent = freed ? 'Space freed' : 'Overview';
    qual.textContent = freed ? 'freed' : 'can go';
    say(`${freed ? +(FREE + CAN_GO).toFixed(2) : FREE} GB free of ${DISK} GB.`, instant);
    junkFig.style.opacity = freed ? '0' : '';
    clean.textContent = freed ? 'Done' : `Clean ${CAN_GO} GB`;
    setDigits(readN, freed ? +(USED - CAN_GO).toFixed(2) : USED, instant ? { instant: true } : undefined);
    for (const b of all) if (b.after !== undefined && b.size) b.size.textContent = gbText(freed ? b.after : b.gb);
    TOPS.forEach((id) => keySize(id, gbText(freed && byId[id].after !== undefined ? byId[id].after : byId[id].gb)));
    keySize('g', freed ? 'Freed' : gbText(CAN_GO));
    // the same arrangement with the new sizes, so every block stays where it was and only gives or takes room
    const at = freed ? arrange(Object.fromEntries(TOPS.map((id) => [id, byId[id].after ?? byId[id].gb]))) : null;
    const move = (b, r) => (instant || still.matches ? jump(b, r) : go(b, r));
    tops.forEach((t) => {
      const r = at ? at[byIdOf(t)] : t.rest, sx = r[2] / t.rest[2], sy = r[3] / t.rest[3];
      move(t, r);
      const kids = (p) => p.kids.forEach((k) => {
        const kr = [k.rest[0] * sx, k.rest[1] * sy, k.rest[2] * sx, k.rest[3] * sy];
        if (k.go) { if (freed) { k.leaving = !(instant || still.matches); if (k.leaving) go(k, centre(kr)); else { jump(k, centre(kr)); show(k, false); } } else { show(k, true); k.leaving = false; move(k, kr); } }
        else move(k, kr);
        kids(k);
      });
      kids(t);
    });
    if (instant || still.matches) for (const b of all) bare(b);
  }

  // ---- the pointer: the block pointed at is outlined and named on the detail line
  const detail = q('.mp-detail'), named = all.filter((b) => b.name);
  let hot = null;
  function point(b) {
    if (b === hot) return;
    if (hot) { hot.el.classList.remove('is-hot'); }
    keys.forEach((k) => k.classList.remove('is-hot'));
    hot = b;
    // the orange block has no name of its own: it is outlined, and the detail line stays out
    detail.classList.toggle('is-on', !!(b && b.size));
    if (!b) return;
    b.el.classList.add('is-hot');
    if (!b.size) return;
    let t = b; while (t.parent) t = t.parent;
    keyOf(byIdOf(t))?.classList.add('is-hot');
    detail.children[0].style.background = getComputedStyle(b.el).backgroundColor;
    detail.children[1].textContent = b.name;
    detail.children[2].textContent = b.level === 1 ? '' : t.name;
    detail.children[3].textContent = b.size.textContent;
  }
  const under = (e) => {
    let best = null;
    for (const b of named) {
      if (!b.shown) continue;
      const r = b.el.getBoundingClientRect();
      if (e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom && (!best || b.level > best.level)) best = b;
    }
    return best;
  };
  const calm = () => state === 'rest' || state === 'freed';
  pic.addEventListener('pointermove', (e) => { if (calm()) point(under(e)); });
  pic.addEventListener('pointerleave', () => point(null));
  pic.addEventListener('pointerdown', (e) => {
    if (!calm()) return;
    const b = under(e);
    point(b);
    if (!b || still.matches) return;
    b.el.classList.add('is-press');
    setTimeout(() => b.el.classList.remove('is-press'), 140);
  });
  keys.forEach((k) => {
    k.addEventListener('pointerenter', (e) => { if (e.pointerType !== 'touch' && calm()) point(byId[k.dataset.b === 'g' ? 'go' : k.dataset.b]?.shown ? byId[k.dataset.b === 'g' ? 'go' : k.dataset.b] : null); if (k.dataset.b === 'g') k.classList.add('is-hot'); });
    k.addEventListener('pointerleave', () => { point(null); k.classList.remove('is-hot'); });
  });

  again.addEventListener('click', () => { if (off(again)) return; point(null); if (still.matches) restAll(); else film(); });
  clean.addEventListener('click', () => { if (!off(clean) && calm()) { point(null); free(); } });

  // ---- start: the live window takes the render's place
  win.classList.add('is-live');
  again.removeAttribute('tabindex'); clean.removeAttribute('tabindex');
  win.removeAttribute('aria-hidden');
  for (const e of [q('.aw-side'), pic, detail, q('.aw-pane > .a-title'), q('.aw-pane > .a-head'), line]) e?.setAttribute('aria-hidden', 'true');
  if (still.matches || !('IntersectionObserver' in window)) restAll();
  else {
    first();
    let played = false;
    new IntersectionObserver((es) => {
      const on = es[es.length - 1].isIntersecting;
      if (on && !played) { played = true; film(); }
      else if (!on && state === 'film') restAll();
    }, { threshold: .4 }).observe(win);
  }
  still.addEventListener('change', () => { if (still.matches && state !== 'freed') restAll(); });
}
