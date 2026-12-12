// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "Find your biggest files". In Finder every file is an icon of the same size, which is why nobody knows which files
// fill the disk. The picture opens as that calm grid: about three dozen pages, one size, names under the first row.
// When it comes into view a sweep of light passes over the grid and every file takes its true size: the sample Mac's
// twelve largest files (sample.js FILES) grow, area following their GB on one scale, and settle in rows, largest
// first, each with its name and size; every other file shrinks to a speck and falls back. The figure rolls up to
// their sum. Then it rests and breathes. Out of view and back, it plays again (unless the visitor picked something).
// The visitor's hand, on top: pointing at a file lifts it and shows one note from the sample ("Opened 2 years ago",
// "2 copies"); a press picks it (a tick, and the caption says what is picked); a second press lets go. Nothing is
// removed here. On a touch screen a press does both.
// Reduced motion: the true sizes from the start. Without scripts: the words, a plain list of the twelve, the figure.
import { FILES } from './sample.js';
import { Spring, ticker, inView, still, setDigits, held } from './motion.js';

const sec = document.getElementById('files');
if (sec && sec.querySelector('.fs-stage')) start();

function start() {
  const stage = sec.querySelector('.fs-stage'), box = sec.querySelector('.fs-files'), sweep = sec.querySelector('.fs-sweep');
  const figN = sec.querySelector('.fs-n'), cap = sec.querySelector('.fs-cap');
  const CAP = cap.textContent.trim();
  const fine = matchMedia('(hover: hover) and (pointer: fine)');
  const NS = 'http://www.w3.org/2000/svg';
  const f1 = (v) => (Math.round(v * 10) / 10).toFixed(1);
  const TOTAL = FILES.reduce((s, f) => s + f.gb, 0);

  // the plain list in the markup is the same twelve, for a browser without scripts
  const plain = [...sec.querySelectorAll('.fs-list li')].map((li) => li.textContent.trim()).join('|');
  if (plain !== FILES.map((f) => `${f.name}, ${f1(f.gb)} GB`).join('|')) console.error('files.js: the plain list differs from sample.js FILES');
  sec.classList.add('fs-js');

  // ---- the drawing: a page with a folded corner and a small preview of its kind, in an 80 by 100 box
  const PW = 80, PH = 100, FOLD = 22;
  const n2 = (v) => +v.toFixed(2);
  const rect = (x, y, w, h, r, c, extra = '') => `<rect class="${c}" x="${n2(x)}" y="${n2(y)}" width="${n2(w)}" height="${n2(h)}" rx="${n2(r)}"${extra}/>`;
  // a continuous corner on the three plain corners: the curve starts further out and eases in
  const PAGE = (() => {
    const k = 7 * 1.45, t = k * 0.6;
    return `M${n2(k)} 0H${PW - FOLD}L${PW} ${FOLD}V${n2(PH - k)}C${PW} ${n2(PH - k + t)} ${n2(PW - k + t)} ${PH} ${n2(PW - k)} ${PH}`
      + `H${n2(k)}C${n2(k - t)} ${PH} 0 ${n2(PH - k + t)} 0 ${n2(PH - k)}V${n2(k)}C0 ${n2(k - t)} ${n2(k - t)} 0 ${n2(k)} 0Z`;
  })();
  const FOLDP = `M${PW - FOLD} 0V${FOLD - 6}Q${PW - FOLD} ${FOLD} ${PW - FOLD + 6} ${FOLD}H${PW}Z`;
  const FOLDS = `M${PW - FOLD} ${FOLD - 2}Q${PW - FOLD + 1} ${FOLD + 3} ${PW - FOLD + 7} ${FOLD + 3}H${PW}V${FOLD}H${PW - FOLD + 6}Q${PW - FOLD} ${FOLD} ${PW - FOLD} ${FOLD - 6}Z`;
  const hills = (x, y, w, h) => `<circle class="k5" cx="${n2(x + w * 0.74)}" cy="${n2(y + h * 0.3)}" r="${n2(h * 0.12)}"/>`
    + `<path class="k2" d="M${n2(x)} ${n2(y + h * 0.74)}Q${n2(x + w * 0.3)} ${n2(y + h * 0.3)} ${n2(x + w * 0.6)} ${n2(y + h * 0.68)}T${n2(x + w)} ${n2(y + h * 0.58)}V${n2(y + h)}H${n2(x)}Z"/>`
    + `<path class="k1" d="M${n2(x)} ${n2(y + h * 0.9)}Q${n2(x + w * 0.45)} ${n2(y + h * 0.6)} ${n2(x + w)} ${n2(y + h * 0.92)}V${n2(y + h)}H${n2(x)}Z"/>`;
  const lines = (x, y, ws, gap, c = 'k5') => ws.map((w, i) => rect(x, y + i * gap, w, 2.6, 1.3, c)).join('');
  const PREVIEW = {
    film() {
      let s = rect(9, 30, 62, 46, 4, 'k0');
      for (let i = 0; i < 7; i++) s += rect(12.4 + i * 8.2, 32.6, 4.4, 3, 1, 'kp') + rect(12.4 + i * 8.2, 70.4, 4.4, 3, 1, 'kp');
      return s + `<clipPath id="ID-c"><rect x="12" y="38.5" width="56" height="29" rx="2"/></clipPath>`
        + `<g clip-path="url(#ID-c)">${rect(12, 38.5, 56, 29, 2, 'k4')}${hills(12, 38.5, 56, 29)}</g>`
        + `<path class="kp" d="M36.6 47.2V58.8L46.4 53Z" opacity=".92"/>`;
    },
    zip() {
      let s = '';
      for (let y = 0, i = 0; y < 50; y += 5, i++) s += rect(i % 2 ? 40 : 35, y + 1, 5, 3.4, 1.2, 'k1');
      return s + rect(33.5, 51, 13, 20, 4, 'k0') + rect(37, 61.5, 6, 6.5, 2, 'kp') + rect(14, 82, 22, 2.6, 1.3, 'k5') + rect(44, 82, 22, 2.6, 1.3, 'k5');
    },
    wave() {
      const H = [8, 16, 26, 14, 34, 22, 40, 18, 30, 12, 24, 10, 6];
      return rect(12, 16, 26, 3.2, 1.6, 'k1') + rect(12, 23, 18, 2.6, 1.3, 'k5')
        + H.map((h, i) => rect(12.6 + i * 4.4, 60 - h / 2, 2.6, h, 1.3, i % 3 === 1 ? 'k3' : 'k2')).join('') + rect(12, 86, 56, 2, 1, 'k5');
    },
    scan() {
      return rect(12, 14, 30, 3.6, 1.8, 'k1') + lines(12, 24, [52, 46, 50, 30], 6)
        + `<clipPath id="ID-c"><rect x="12" y="50" width="56" height="26" rx="2.5"/></clipPath>`
        + `<g clip-path="url(#ID-c)">${rect(12, 50, 56, 26, 2.5, 'k4')}${hills(12, 50, 56, 26)}</g>` + lines(12, 82, [44, 30], 6);
    },
    slides() {
      return rect(8, 32, 64, 42, 4, 'k3') + rect(14, 38, 26, 4, 2, 'kp', ' opacity=".9"')
        + rect(16, 58, 7, 10, 1.5, 'k5') + rect(27, 52, 7, 16, 1.5, 'k5') + rect(38, 47, 7, 21, 1.5, 'kp') + rect(49, 55, 7, 13, 1.5, 'k5')
        + rect(36.5, 74, 7, 8, 1, 'k1') + rect(26, 82, 28, 3, 1.5, 'k1');
    },
    photo() {
      return `<clipPath id="ID-c"><rect x="10" y="26" width="60" height="62" rx="3.5"/></clipPath>`
        + `<g clip-path="url(#ID-c)">${rect(10, 26, 60, 62, 3.5, 'k4')}${hills(10, 26, 60, 62)}</g>`;
    },
    doc() { return rect(12, 14, 26, 3.6, 1.8, 'k1') + lines(12, 26, [56, 52, 56, 48, 54, 40, 56, 50, 30], 6.6); },
    sheet() {
      let s = rect(10, 26, 60, 8, 2, 'k3');
      for (let r = 0; r < 7; r++) s += rect(10, 37 + r * 7, 60, 0.9, 0.45, 'k4');
      return s + rect(29, 26, 0.9, 85 - 26, 0.45, 'k4') + rect(49, 26, 0.9, 85 - 26, 0.45, 'k4') + rect(12, 14, 24, 3.6, 1.8, 'k1');
    },
  };
  const KIND = { film: 'film', box: 'zip', music: 'wave', image: 'scan', folder: 'slides' };
  const FILL = ['photo', 'doc', 'film', 'sheet', 'zip', 'photo', 'wave', 'doc', 'slides', 'photo', 'sheet', 'doc'];
  let uid = 0;
  function page(kind, big) {
    const id = `fs${++uid}`;
    const s = document.createElementNS(NS, 'svg');
    s.classList.add('preview-' + kind);
    s.setAttribute('viewBox', `0 0 ${PW} ${PH}`); s.setAttribute('aria-hidden', 'true'); s.setAttribute('focusable', 'false');
    s.innerHTML = `<path class="fs-pg" d="${PAGE}"/>${PREVIEW[kind]().replaceAll('ID-', `${id}-`)}`
      + `<path class="fs-fold-s" d="${FOLDS}"/><path class="fs-fold" d="${FOLDP}"/>`
      + `<path class="sh-over" d="${PAGE}" fill="url(#fs-sh)"/><path class="fs-gr sh-grain" d="${PAGE}" fill="url(#fs-grain)"/>`
      + (big ? `<path class="fs-ring" d="${PAGE}"/>` : '');
    return s;
  }
  const defs = document.createElementNS(NS, 'svg');
  defs.setAttribute('width', '0'); defs.setAttribute('height', '0'); defs.setAttribute('aria-hidden', 'true'); defs.classList.add('vh');
  defs.innerHTML = '<defs><linearGradient id="fs-sh" class="sh-form" x1="0" y1="0" x2="1" y2="1"><stop class="sh-0" offset="0"/><stop class="sh-1" offset=".45"/><stop class="sh-2" offset="1"/></linearGradient>'
    + '<pattern id="fs-grain" patternUnits="userSpaceOnUse" width="80" height="80"><image href="assets/grain.webp" width="80" height="80" preserveAspectRatio="none"/></pattern></defs>';
  stage.append(defs);

  // ---- the files: the twelve (buttons) and the others (drawn only)
  const ago = (m) => (m < 12 ? (m === 1 ? 'Opened last month' : `Opened ${m} months ago`) : m < 24 ? 'Opened over a year ago' : `Opened ${Math.floor(m / 12)} years ago`);
  const TICK = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M7.2 12.4L10.6 15.6L16.8 8.8" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>';
  function make(f, i) {
    const big = !!f;
    const el = document.createElement(big ? 'button' : 'div');
    el.className = `fs-f ${big ? 'is-big' : 'fs-dot'}`;
    el.style.setProperty('--i', i);
    const ic = document.createElement('span'); ic.className = 'fs-ic';
    if (big) ic.append(page(KIND[f.kind], true));
    const lab = document.createElement('span'); lab.className = 'fs-l'; lab.setAttribute('aria-hidden', 'true');
    const ln = document.createElement('span'); ln.className = 'fs-l-n';
    const ls = document.createElement('span'); ls.className = 'fs-l-s';
    lab.append(ln, ls);
    el.append(ic, lab);
    const o = { f, el, ic, lab, ln, ls, big, i, x: new Spring(0), y: new Spring(0), s: new Spring(1), op: new Spring(1),
      la: new Spring(0, 30), sz: new Spring(0, 30), h: new Spring(0, 30), gone: false, cell: 0 };
    if (big) {
      el.type = 'button';
      el.setAttribute('aria-pressed', 'false');
      el.setAttribute('aria-label', `${f.name}, ${f1(f.gb)} GB`);
      ln.textContent = f.name; ls.textContent = `${f1(f.gb)} GB`;
      const note = document.createElement('span'); note.className = 'fs-note'; note.setAttribute('aria-hidden', 'true');
      note.textContent = f.twin ? '2 copies' : ago(f.months);
      const tick = document.createElement('span'); tick.className = 'fs-tick'; tick.innerHTML = TICK;
      el.append(note, tick);
      o.note = note; o.tick = tick;
    } else {
      el.setAttribute('aria-hidden', 'true');
      const sp = document.createElement('span'); sp.className = 'fs-sp';
      el.append(sp); o.sp = sp;
    }
    return o;
  }
  const big = FILES.map((f, i) => make(f, i));
  const byId = new Map(big.map((o) => [o.f.id, o]));
  let dots = [];
  // the names under the first row's other files, by the kind they are drawn as
  const OTHER_NAMES = { photo: ['Beach.jpg', 'Sketch.png', 'Garden.jpg'], doc: ['Notes.txt', 'Recipe.pdf', 'Letter.pdf'], film: ['Clip.mov', 'Party.mov'],
    sheet: ['Budget.numbers', 'Plan.numbers'], zip: ['Archive.zip', 'Fonts.zip'], wave: ['Song.m4a', 'Voice memo.m4a'], slides: ['Talk.key', 'Pitch.key'] };
  const ROW_ONE = ['f8', 'f9', 'f12', 'f3'];       // the twelve that stand in the grid's named first row: short names

  // ---- layout: the grid (every file one size) and the true sizes (area follows GB, one scale)
  let L = null;
  const ctx = document.createElement('canvas').getContext('2d');
  function textW(t, px) { ctx.font = `500 ${px}px "Funnel Sans", system-ui, sans-serif`; return ctx.measureText(t).width; }
  // how many lines a name takes in a width (the browser wraps at spaces; a long word breaks anywhere)
  function nLines(t, w, px) {
    let n = 1, cur = 0;
    const sp = textW(' ', px);
    for (const word of t.split(' ')) {
      const ww = textW(word, px);
      if (cur && cur + sp + ww > w) { n++; cur = ww; } else cur += (cur ? sp : 0) + ww;
      while (cur > w) { n++; cur -= w; }
    }
    return n;
  }
  function layout() {
    const W = stage.clientWidth;
    if (!W) return null;
    const phone = W < 520, px = phone ? 11 : 12.5, lh = phone ? 13 : 16;
    // the grid
    const g = phone ? 34 : W < 820 ? 42 : 46;
    const cols = Math.max(5, Math.min(10, Math.floor(W / (g * 1.82))));
    const rows = cols < 8 ? 5 : 4, N = cols * rows, cw = W / cols;
    const nameH = (cw < 70 ? 3 : 2) * lh + 6, rowH = g * 1.25 + 8 + nameH + (phone ? 4 : 10);
    const gridH = rows * rowH;
    // which cells hold the twelve: a few in the named first row, the others spread over the rest, never two touching
    const n1 = cols >= 8 ? 4 : 3, cells = new Map();
    ROW_ONE.slice(0, n1).forEach((id, j) => cells.set(id, Math.round(j * (cols - 1) / (n1 - 1)) + (j === n1 - 1 ? 0 : j % 2)));
    const rest = FILES.filter((f) => !cells.has(f.id));
    const free = [];
    for (let c = cols; c < N; c++) free.push(c);
    const seed = [0.2, 0.75, 0.4, 0.9, 0.1, 0.6, 0.3, 0.85, 0.5, 0.05, 0.7, 0.35];
    rest.forEach((f, j) => {
      const span = free.length / rest.length;
      const at = Math.min(free.length - 1, Math.floor(j * span + seed[j % seed.length] * (span - 0.01)));
      cells.set(f.id, free[at]);
    });
    // the true sizes: rows, largest first, a pair of copies always together; the largest scale that fits
    const minLW = phone ? 62 : 104, G = phone ? 8 : 22, RG = phone ? 14 : 26, Hmax = phone ? 640 : W < 820 ? 580 : 600;
    const units = [];
    for (const f of [...FILES].sort((a, b) => b.gb - a.gb)) {
      const u = f.twin && units.find((x) => x[0].twin === f.twin);
      if (u) u.push(f); else units.push([f]);
    }
    const kMax = (phone ? W * 0.47 : Math.min(W * 0.3, 236)) / Math.sqrt(FILES[0].gb);
    let best = null;
    for (let k = kMax; k > 8; k -= 0.25) {
      const sz = (f) => {
        const w = k * Math.sqrt(f.gb), sw = Math.max(w + 4, minLW, ...f.name.split(' ').map((t) => textW(t, px) + 4));
        return { w, h: w * PH / PW, sw, lines: nLines(f.name, sw - 2, px) };
      };
      // as few rows as fit, then the breaks that leave the rows most even (no lone file at the end)
      const us = units.map((u) => u.map(sz)), uw = us.map((q) => q.reduce((s, x) => s + x.sw, 0) + G * (q.length - 1));
      if (uw.some((w) => w > W)) continue;
      let R = 1;
      for (let i = 0, rw = -G; i < uw.length; i++) { if (rw + G + uw[i] > W) { R++; rw = uw[i]; } else rw += G + uw[i]; }
      const n = units.length, span = (i, j) => uw.slice(i, j).reduce((s, w) => s + w, 0) + G * (j - i - 1);
      const cost = Array.from({ length: R + 1 }, () => new Array(n + 1).fill(Infinity)), back = cost.map((r) => r.map(() => 0));
      cost[0][0] = 0;
      for (let r = 1; r <= R; r++) for (let j = 1; j <= n; j++) for (let i = r - 1; i < j; i++) {
        const w = span(i, j);
        if (w > W || cost[r - 1][i] === Infinity) continue;
        const c = cost[r - 1][i] + ((W - w) / W) ** 2;
        if (c < cost[r][j]) { cost[r][j] = c; back[r][j] = i; }
      }
      const out = [];
      for (let r = R, j = n; r > 0; r--) {
        const i = back[r][j], row = [];
        for (let u = i; u < j; u++) units[u].forEach((f, q) => row.push({ f, ...us[u][q] }));
        out.unshift(row); j = i;
      }
      let y = 0;
      const place = new Map();
      out.forEach((r) => {
        const ih = Math.max(...r.map((q) => q.h)), lab = Math.max(...r.map((q) => q.lines)) * lh + 1 + lh;
        // a full row spreads to the width; the last row keeps the others' spacing
        const used = r.reduce((s, q) => s + q.sw, 0), gap = r.length > 1 ? Math.min(G * 3, (W - used) / (r.length - 1)) : G;
        let x = 0;
        for (const q of r) { place.set(q.f.id, { ...q, cx: x + q.sw / 2, by: y + ih }); x += q.sw + gap; }
        y += ih + 8 + lab + RG;
      });
      const H = y - RG;
      if (H <= Hmax || k <= 8.25) { best = { k, place, H }; break; }
    }
    return { W, phone, px, lh, g, cols, rows, N, cw, rowH, gridH, cells, ...best, stageH: Math.ceil(Math.max(gridH, best.H) + 4) };
  }
  const gridPos = (cell) => ({ x: ((cell % L.cols) + 0.5) * L.cw, y: Math.floor(cell / L.cols) * L.rowH + L.g * 1.25 });

  // builds the elements for a layout, and puts every file where the state says (grid or true size), at once
  let sized = false;   // true: the true sizes; false: the grid
  function build() {
    const nl = layout();
    if (!nl) return;
    L = nl;
    stage.style.height = `${L.stageH}px`;
    stage.style.setProperty('--fs-lpx', `${L.px}px`); stage.style.setProperty('--fs-llh', `${L.lh}px`);
    // the others: as many as the grid has free cells
    const taken = new Set(L.cells.values());
    const need = [];
    for (let c = 0; c < L.N; c++) if (!taken.has(c)) need.push(c);
    while (dots.length < need.length) dots.push(make(null, dots.length));
    for (const d of dots.splice(need.length)) d.el.remove();
    // each other file's kind: a fixed scramble, never the same kind as the file beside it or above it
    const kindAt = new Map(big.map((o) => [L.cells.get(o.f.id), KIND[o.f.kind]]));
    dots.forEach((d, j) => {
      d.cell = need[j];
      const near = [kindAt.get(d.cell - 1), kindAt.get(d.cell - L.cols)];
      let n = (d.cell * 37 + 11) % FILL.length;
      while (near.includes(FILL[n])) n = (n + 5) % FILL.length;
      const kind = FILL[n];
      kindAt.set(d.cell, kind);
      if (d.kind !== kind) { d.kind = kind; d.ic.replaceChildren(page(kind, false)); }
    });
    box.replaceChildren(...dots.map((d) => d.el), ...big.map((o) => o.el));
    for (const o of big) o.halfNote = o.note.offsetWidth / 2;
    for (const o of big) {
      const p = L.place.get(o.f.id);
      o.bw = p.w; o.bh = p.h; o.sw = p.sw; o.cell = L.cells.get(o.f.id);
      o.el.style.width = `${n2(p.sw)}px`; o.el.style.height = `${n2(p.h + 8 + 3 * L.lh + 1)}px`;
      sizeIc(o, p.w, p.h);
      o.tick.style.left = `${n2((p.sw - p.w) / 2 - 9)}px`; o.tick.style.top = '-9px';
      const half = o.halfNote;
      const centre = Math.max(half, Math.min(L.W - half, p.cx));
      o.note.style.left = `${n2(centre - p.cx + p.sw / 2)}px`;
      o.note.style.top = `${n2(Math.min(p.h * 0.5, 22))}px`;
    }
    const used = {};
    for (const d of dots) {
      d.bw = L.g; d.bh = L.g * PH / PW; d.sw = L.cw;
      d.el.style.width = `${n2(L.cw)}px`; d.el.style.height = `${n2(d.bh + 8 + 2 * L.lh)}px`;
      sizeIc(d, d.bw, d.bh);
      const r = Math.floor(d.cell / L.cols);
      if (r === 0) { used[d.kind] = (used[d.kind] || 0) + 1; d.ln.textContent = OTHER_NAMES[d.kind][(used[d.kind] - 1) % OTHER_NAMES[d.kind].length]; }
      else d.ln.textContent = '';
      d.sp.style.left = `${n2(L.cw / 2 - 2)}px`; d.sp.style.top = `${n2(d.bh * 0.86 - 2)}px`;
    }
    put(true);
  }
  function sizeIc(o, w, h) {
    o.ic.style.width = `${n2(w)}px`; o.ic.style.height = `${n2(h)}px`; o.ic.style.left = `${n2((o.sw - w) / 2)}px`;
    o.lab.style.top = `${n2(h + 8)}px`;
  }
  // the label's width: the cell's in the grid, the slot's at true size
  function labelFor(o, inGrid) {
    const w = inGrid ? L.cw - 4 : o.sw;
    o.lab.style.width = `${n2(w)}px`; o.lab.style.left = `${n2((o.sw - w) / 2)}px`;
  }
  // where each file goes in a state; `now` jumps there
  function put(now) {
    for (const o of big) {
      const gp = gridPos(o.cell), p = L.place.get(o.f.id);
      const named = Math.floor(o.cell / L.cols) === 0;
      if (sized) { o.x.to = p.cx; o.y.to = p.by; o.s.to = 1; o.la.to = 1; o.sz.to = 1; }
      else { o.x.to = gp.x; o.y.to = gp.y; o.s.to = L.g / o.bw; o.la.to = named ? 1 : 0; o.sz.to = 0; }
      labelFor(o, !sized);
      if (now) for (const k of ['x', 'y', 's', 'la', 'sz']) o[k].jump(o[k].to);
    }
    for (const d of dots) {
      const gp = gridPos(d.cell);
      d.x.to = gp.x; d.y.to = gp.y + (sized ? 14 : 0); d.s.to = sized ? SPECK : 1; d.op.to = sized ? 0 : 1;
      d.la.to = !sized && d.ln.textContent ? 1 : 0;
      labelFor(d, true);
      if (now) for (const k of ['x', 'y', 's', 'op', 'la']) d[k].jump(d[k].to);
    }
    if (now) draw();
  }

  // ---- the play: a sweep crosses the grid; each file it passes takes its true size
  let sweeping = false, sweepT = 0;          // ms since the sweep began (below 0: the still grid before it)
  const SWEEP = 900, SPECK = 0.12;
  const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2);
  let cum = 0, landed = 0;
  function trigger(o) {
    o.gone = true;
    if (o.big) {
      o.x.w = o.y.w = 13; o.x.z = o.y.z = 0.86; o.s.w = 15; o.s.z = 0.72;
      const p = L.place.get(o.f.id);
      o.x.to = p.cx; o.y.to = p.by; o.s.to = 1;
      // its name comes when it has grown into its slot; the size a moment later
      o.la.w = 60; o.la.to = 0;
      tk.later(440, () => { labelFor(o, false); o.la.w = 22; o.la.to = 1; });
      tk.later(560, () => { o.sz.to = 1; });
      cum += o.f.gb; landed++;
      sec.classList.remove('is-grid');
      setDigits(figN, +f1(cum), landed === big.length ? { last: true } : undefined);
    } else {
      o.s.w = 18; o.y.w = 10; o.op.w = 12;
      o.s.to = SPECK; o.op.to = 0.5; o.y.to += 14; o.la.to = 0;
      // the speck falls back out of sight
      tk.later(360, () => { o.op.w = 5; o.op.to = 0; });
    }
  }
  function play() {
    sized = true;
    for (const o of [...big, ...dots]) { o.gone = false; for (const k of ['x', 'y', 's', 'op']) { o[k].w = 38; o[k].z = 1; } }
    cum = 0; landed = 0;
    setDigits(figN, 0, { instant: true });
    sec.classList.remove('is-rest');
    sweeping = true; sweepT = -520; L.named = false;          // a breath of the still grid before the light moves
    tk.wake();
  }
  function settle(toSized) {
    sweeping = false; tk.clear();
    sized = toSized;
    for (const o of [...big, ...dots]) o.gone = toSized;
    put(true);
    setDigits(figN, toSized ? +f1(TOTAL) : 0, { instant: true });
    sweep.style.opacity = '0';
    sec.classList.toggle('is-rest', toSized && !still.matches);
    sec.classList.toggle('is-grid', !toSized);
  }

  function step() {
    let busy = false;
    if (sweeping) {
      sweepT += 1000 / 240;
      if (sweepT >= 0) {
        // the light comes: the first row's names step aside first, so no growing file lies on a name
        if (!L.named) { L.named = true; for (const o of [...big, ...dots]) if (!o.gone) { o.la.w = 48; o.la.to = 0; } }
        const t = Math.min(1, sweepT / SWEEP), bw = L.W * 0.34;
        const bc = -bw / 2 + ease(t) * (L.W + bw);
        L.bc = bc;
        for (const o of [...big, ...dots]) if (!o.gone && gridPos(o.cell).x <= bc) trigger(o);
        if (t >= 1) sweeping = false;
      }
      busy = true;
    }
    for (const o of big) for (const k of ['x', 'y', 's', 'la', 'sz', 'h']) busy = !o[k].step() || busy;
    for (const d of dots) for (const k of ['x', 'y', 's', 'op', 'la']) busy = !d[k].step() || busy;
    if (!busy && sized && !still.matches && inside) sec.classList.add('is-rest');
    return busy;
  }
  function draw() {
    if (!L) return;
    if (sweeping && sweepT >= 0 && L.bc !== undefined) {
      const t = Math.min(1, sweepT / SWEEP);
      sweep.style.setProperty('--fs-x', `${n2(L.bc - L.W * 0.17)}px`);
      sweep.style.opacity = `${n2(Math.sin(Math.PI * t))}`;
    } else sweep.style.opacity = '0';
    for (const o of [...dots, ...big]) {
      const lift = o.big ? o.h.x : 0;
      // the box stays inside the picture; what it holds is shifted by what that costs (only while it is small)
      const left = o.x.x - o.sw / 2, at = Math.min(Math.max(left, 0), Math.max(0, L.W - o.sw)), dx = left - at;
      o.el.style.transform = `translate(${n2(at)}px,${n2(o.y.x - o.bh)}px)`;
      o.ic.style.transform = `translate(${n2(dx)}px,${n2(-6 * lift)}px) scale(${n2(Math.max(0.02, o.s.x * (1 + 0.03 * lift)))})`;
      if (!o.big) {
        o.el.style.opacity = `${n2(Math.max(0, o.op.x))}`;
        const pg = Math.min(1, Math.max(0, (o.s.x - 0.2) / 0.45));
        o.ic.style.opacity = `${n2(pg)}`; o.sp.style.opacity = `${n2(1 - pg)}`;
      }
      o.lab.style.opacity = `${n2(Math.min(1, Math.max(0, o.la.x)))}`;
      if (o.big) {
        o.ls.style.opacity = `${n2(Math.min(1, Math.max(0, o.sz.x)))}`;
        o.lab.style.transform = `translate(${n2(dx)}px,${n2(-6 * lift)}px)`;
        o.el.style.zIndex = o.h.to > 0 ? '3' : o.s.x > 1.02 || o.s.x < 0.98 ? '1' : '2';
      }
    }
  }
  const tk = ticker(step, draw);

  // ---- the visitor's hand: point to lift and read a note, press to pick
  const picked = new Set();
  function sayPicked() {
    if (!picked.size) { cap.textContent = CAP; return; }
    const gbs = [...picked].reduce((s, id) => s + byId.get(id).f.gb, 0);
    cap.textContent = `Picked: ${picked.size} ${picked.size === 1 ? 'file' : 'files'}, ${f1(gbs)} GB`;
  }
  function lift(o, on) {
    o.h.to = on && !still.matches ? 1 : 0;
    o.el.classList.toggle('is-note', on);
    tk.wake();
  }
  for (const o of big) {
    o.el.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && fine.matches && sized && !sweepRunning()) lift(o, true); });
    o.el.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') lift(o, false); });
    o.el.addEventListener('focus', () => { if (o.el.matches(':focus-visible')) lift(o, true); });
    o.el.addEventListener('blur', () => lift(o, false));
    o.el.addEventListener('click', () => {
      if (!sized) return;
      if (sweepRunning()) settle(true);
      const on = !picked.has(o.f.id);
      if (on) picked.add(o.f.id); else picked.delete(o.f.id);
      o.el.setAttribute('aria-pressed', String(on));
      // a touch has no pointing: the press shows the note too, on this file only
      if (!fine.matches) for (const p of big) lift(p, p === o);
      sayPicked();
      if (picked.size) { if (toured && toured !== o) lift(toured, false); toured = null; } else if (!hand) tour(QUIET);
    });
  }
  const sweepRunning = () => sweeping;

  // ---- the tour: once the files stand at their true sizes, one after another lifts and shows its note by itself,
  // largest first. A pointer on the picture or a picked file takes it over; the tour goes on after a quiet spell.
  const TOUR = 2400, QUIET = 3000;
  let tourT = 0, turn = 0, hand = false, toured = null;
  function tour(ms) {
    clearTimeout(tourT);
    tourT = setTimeout(() => {
      if (!inside || still.matches) return;
      if (sized && !sweepRunning() && !hand && !picked.size && !document.hidden && !held(sec)) {
        if (toured) lift(toured, false);
        toured = big[turn++ % big.length];
        lift(toured, true);
      }
      tour(TOUR);
    }, ms);
  }
  const untour = () => { clearTimeout(tourT); if (toured) { lift(toured, false); toured = null; } };
  stage.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { hand = true; untour(); } });
  stage.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') { hand = false; tour(QUIET); } });

  // ---- when it plays
  let inside = false, ready = false;
  function begin() {
    build();
    ready = !!L;
    if (!ready) return;
    settle(still.matches);
    if (inside) enter();
  }
  function enter() {
    if (still.matches || held(sec) || picked.size) { if (!sized || sweepRunning()) settle(true); else sec.classList.toggle('is-rest', !still.matches); return; }
    play();
    turn = 0; tour(3600);
  }
  inView(stage, (on) => {
    inside = on;
    if (!ready) return;
    if (on) enter();
    else {
      untour();
      sec.classList.remove('is-rest');
      for (const o of big) lift(o, false);
      if (!picked.size) settle(still.matches);
      else settle(true);
      sec.classList.remove('is-rest');
    }
  }, 0.35);
  // a new width: the same state, laid out again
  let lastW = 0;
  new ResizeObserver(() => {
    const w = stage.clientWidth;
    if (!ready || Math.abs(w - lastW) < 1) return;
    lastW = w;
    const was = sized;
    build();
    settle(was || sweepRunning());
  }).observe(stage);
  still.addEventListener?.('change', () => { if (still.matches && ready) settle(true); });
  lastW = stage.clientWidth;
  begin();
  document.fonts?.ready.then(() => { if (ready && !sweepRunning()) { const was = sized; build(); settle(was); } });
}
