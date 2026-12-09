// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "What is yours stays yours": the sample Mac's twelve files of its own (sample.js FILES) on a table, each drawn with its
// own face (a film, an archive, a stack of prints, a waveform, a page, a slide), and the app's three views of them
// (docs/SPEC.md, "Your own files: Largest, Old and Duplicates", and "Duplicates"):
//   Largest     every file as large as its size (area follows GB, with a floor), biggest first, in rows
//   Old         a line of time running down, marked by the years; each year's files in one row, with how long ago
//               they were opened; the files opened this year fall back and cannot be picked here
//   Duplicates  the copies of one file fanned together: the copy that stays behind, with a lock, the other offered;
//               the files with no copy fall back and cannot be picked here
// The same buttons travel between the arrangements on springs, biggest first. A view's files are picked by a press;
// changing the view lets go of the picks (one view's list at a time, as in the app). The end of a pick is the app's:
// "Remove" shows the exact list and its sentence, then "Remove" takes the files off the table and says what was
// freed. "Put the sample back" returns everything. Nothing on the visitor's Mac is touched, and the page says so.
// The files arrive in Largest once, when the table first comes into view; after that only the visitor moves them.
// Reduced motion: everything lands at once. Off screen, whatever still moves lands where it is going.
import { FILES } from './sample.js';
import { Spring, ticker, inView, still, setDigits, held } from './motion.js';

const sec = document.getElementById('files');
if (sec && sec.querySelector('.fl-stage')) start();

function start() {
  const stage = sec.querySelector('.fl-stage'), deck = sec.querySelector('.fl-cards'), extras = sec.querySelector('.fl-extras');
  const figN = sec.querySelector('.fl-n'), cap = sec.querySelector('.fl-cap'), act = sec.querySelector('.fl-act');
  const vbtns = [...sec.querySelectorAll('.fl-v')];
  const say = sec.querySelector('.fl-say');
  const fine = matchMedia('(hover: hover) and (pointer: fine)');
  const NS = 'http://www.w3.org/2000/svg';
  const f1 = (v) => (Math.round(v * 10) / 10).toFixed(1);
  const gbs = (v) => `${f1(v)} GB`;
  const count = (n, one, many) => `${n} ${n === 1 ? one : many}`;
  const sum = (list) => list.reduce((s, f) => s + f.gb, 0);

  // ---- what is on the table, and what each view lists
  const gone = new Set();
  const live = () => FILES.filter((f) => !gone.has(f.id));
  const byGb = [...FILES].sort((a, b) => b.gb - a.gb);
  const rank = new Map(byGb.map((f, i) => [f.id, i]));
  const MAXGB = byGb[0].gb;
  // groups of copies among the files still there; the first of a group is the copy that stays (the sample has no
  // places or dates to choose by; the app keeps a copy outside Downloads, then the oldest)
  function pairs() {
    const g = new Map();
    for (const f of live()) if (f.twin) { if (!g.has(f.twin)) g.set(f.twin, []); g.get(f.twin).push(f); }
    return [...g.values()].filter((x) => x.length > 1).sort((a, b) => b[0].gb - a[0].gb);
  }
  const VIEW = {
    largest: { name: 'Largest', list: () => live(), cap: (l) => `in your ${l.length} largest files` },
    old: { name: 'Old', list: () => live().filter((f) => f.months >= 12), cap: () => 'in files not opened in a year' },
    dupes: { name: 'Duplicates', list: () => pairs().flatMap((g) => g.slice(1)), cap: () => 'in extra copies of the same files' },
  };
  const keepers = () => new Set(pairs().map((g) => g[0].id));

  // ---- the shared paint: the form and the grain (css/shade.css)
  const defs = document.createElementNS(NS, 'svg');
  defs.setAttribute('width', '0'); defs.setAttribute('height', '0'); defs.setAttribute('aria-hidden', 'true');
  defs.classList.add('vh');
  defs.innerHTML = '<defs><linearGradient id="fl-sh" class="sh-form" x1="0" y1="0" x2="1" y2="1"><stop class="sh-0" offset="0"/><stop class="sh-1" offset=".45"/><stop class="sh-2" offset="1"/></linearGradient>'
    + '<pattern id="fl-gr" patternUnits="userSpaceOnUse" width="160" height="160"><image href="assets/grain.webp" width="160" height="160" preserveAspectRatio="none"/></pattern></defs>';
  stage.append(defs);

  // ---- faces. Each file is drawn in its own units (its base width and height); its kind decides the shape.
  const FACE = (f) => (f.kind === 'film' ? 'film' : f.kind === 'music' ? 'audio' : f.kind === 'folder' ? 'slides'
    : f.kind === 'image' ? 'doc' : f.kind === 'box' && /photo/i.test(f.name) ? 'prints' : 'zip');
  const ASPECT = { film: .62, slides: .68, audio: .74, prints: .94, doc: 1.3, zip: 1.24 };
  const SCENE = (f) => (/screen|game/i.test(f.name) ? 'screen' : /lecture/i.test(f.name) ? 'talk' : 'hills');
  const n2 = (v) => +v.toFixed(2);
  const rr = (x, y, w, h, r, cls, extra = '') => `<rect class="${cls}" x="${n2(x)}" y="${n2(y)}" width="${n2(w)}" height="${n2(h)}" rx="${n2(r)}"${extra}/>`;
  function rrPath(x, y, w, h, r) {
    const k = r * 1.4, t = k * .62;   // a continuous corner: the curve starts further out and eases in
    return `M${n2(x + k)} ${n2(y)}H${n2(x + w - k)}C${n2(x + w - k + t)} ${n2(y)} ${n2(x + w)} ${n2(y + k - t)} ${n2(x + w)} ${n2(y + k)}`
      + `V${n2(y + h - k)}C${n2(x + w)} ${n2(y + h - k + t)} ${n2(x + w - k + t)} ${n2(y + h)} ${n2(x + w - k)} ${n2(y + h)}`
      + `H${n2(x + k)}C${n2(x + k - t)} ${n2(y + h)} ${n2(x)} ${n2(y + h - k + t)} ${n2(x)} ${n2(y + h - k)}`
      + `V${n2(y + k)}C${n2(x)} ${n2(y + k - t)} ${n2(x + k - t)} ${n2(y)} ${n2(x + k)} ${n2(y)}Z`;
  }
  function pagePath(w, h) {
    const f = w * .24, k = w * .1, t = k * .62;
    return `M${n2(k)} 0H${n2(w - f)}L${n2(w)} ${n2(f)}V${n2(h - k)}C${n2(w)} ${n2(h - k + t)} ${n2(w - k + t)} ${n2(h)} ${n2(w - k)} ${n2(h)}`
      + `H${n2(k)}C${n2(k - t)} ${n2(h)} 0 ${n2(h - k + t)} 0 ${n2(h - k)}V${n2(k)}C0 ${n2(k - t)} ${n2(k - t)} 0 ${n2(k)} 0Z`;
  }
  const foldPath = (w) => { const f = w * .24, q = f * .3; return `M${n2(w - f)} 0V${n2(f - q)}Q${n2(w - f)} ${n2(f)} ${n2(w - f + q)} ${n2(f)}H${n2(w)}Z`; };
  // a little landscape: a sun and two hills, in a box
  function hills(x, y, w, h) {
    return `<circle class="fi-ink" cx="${n2(x + w * .74)}" cy="${n2(y + h * .3)}" r="${n2(h * .1)}"/>`
      + `<path class="fi-mid" d="M${n2(x)} ${n2(y + h * .72)}Q${n2(x + w * .28)} ${n2(y + h * .34)} ${n2(x + w * .58)} ${n2(y + h * .66)}T${n2(x + w)} ${n2(y + h * .56)}V${n2(y + h)}H${n2(x)}Z"/>`
      + `<path class="fi-lit" d="M${n2(x)} ${n2(y + h * .86)}Q${n2(x + w * .46)} ${n2(y + h * .56)} ${n2(x + w)} ${n2(y + h * .9)}V${n2(y + h)}H${n2(x)}Z"/>`;
  }
  // returns the body (what is shaded and ringed), the face drawn over it, what goes under it, and the corner where
  // the tick sits
  function draw(f, w, h, id) {
    const face = FACE(f);
    let body, over = '', under = '', corner = [0, 0];
    if (face === 'film') {
      body = rrPath(0, 0, w, h, h * .09);
      const bh = h * .17, n = Math.max(6, Math.round(w / (h * .13))), hw = h * .07, hh = h * .075;
      let holes = '';
      for (let i = 0; i < n; i++) {
        const x = (i + .5) * w / n - hw / 2;
        holes += rr(x, (bh - hh) / 2, hw, hh, hh * .3, 'fi-hole') + rr(x, h - bh + (bh - hh) / 2, hw, hh, hh * .3, 'fi-hole');
      }
      const wx = w * .04, wy = bh, ww = w * .92, wh = h - 2 * bh;
      let scene;
      const sc = SCENE(f);
      if (sc === 'screen') {
        const sx = wx + ww * .14, sy = wy + wh * .16, sw = ww * .72, sh2 = wh * .68;
        scene = rr(sx, sy, sw, sh2, wh * .05, 'fi-ink')
          + rr(sx, sy, sw, sh2 * .17, wh * .05, 'fi-lit')
          + rr(sx + sw * .08, sy + sh2 * .32, sw * .5, sh2 * .09, sh2 * .045, 'fi-dark')
          + rr(sx + sw * .08, sy + sh2 * .52, sw * .76, sh2 * .07, sh2 * .035, 'fi-mid')
          + rr(sx + sw * .08, sy + sh2 * .68, sw * .62, sh2 * .07, sh2 * .035, 'fi-mid');
      } else if (sc === 'talk') {
        scene = rr(wx + ww * .08, wy + wh * .14, ww * .5, wh * .5, wh * .04, 'fi-mid')
          + rr(wx + ww * .14, wy + wh * .26, ww * .3, wh * .05, wh * .025, 'fi-ink fi-soft')
          + rr(wx + ww * .14, wy + wh * .38, ww * .22, wh * .05, wh * .025, 'fi-ink fi-soft')
          + `<circle class="fi-ink" cx="${n2(wx + ww * .76)}" cy="${n2(wy + wh * .42)}" r="${n2(wh * .13)}"/>`
          + `<path class="fi-ink" d="M${n2(wx + ww * .6)} ${n2(wy + wh)}Q${n2(wx + ww * .6)} ${n2(wy + wh * .6)} ${n2(wx + ww * .76)} ${n2(wy + wh * .6)}Q${n2(wx + ww * .92)} ${n2(wy + wh * .6)} ${n2(wx + ww * .92)} ${n2(wy + wh)}Z"/>`;
      } else scene = hills(wx, wy, ww, wh);
      const cx = wx + ww / 2, cy = wy + wh * .46, r = wh * .16;
      over = `<path class="fi-band" d="M0 0H${n2(w)}V${n2(bh)}H0ZM0 ${n2(h - bh)}H${n2(w)}V${n2(h)}H0Z" clip-path="url(#${id}-b)"/>${holes}`
        + `<clipPath id="${id}-w">${rr(wx, wy, ww, wh, wh * .04, '')}</clipPath>`
        + rr(wx, wy, ww, wh, wh * .04, 'fi-dark') + `<g clip-path="url(#${id}-w)">${scene}</g>`
        + `<circle class="fi-badge" cx="${n2(cx)}" cy="${n2(cy)}" r="${n2(r)}"/>`
        + `<path class="fi-ink" d="M${n2(cx - r * .32)} ${n2(cy - r * .46)}L${n2(cx + r * .5)} ${n2(cy)}L${n2(cx - r * .32)} ${n2(cy + r * .46)}Z"/>`
        + rr(wx + ww * .06, wy + wh * .86, ww * .88, wh * .035, wh * .02, 'fi-ink fi-faint')
        + rr(wx + ww * .06, wy + wh * .86, ww * (sc === 'hills' ? .52 : .3), wh * .035, wh * .02, 'fi-ink');
      under = `<clipPath id="${id}-b"><path d="${body}"/></clipPath>`;
    } else if (face === 'slides') {
      body = rrPath(0, 0, w, h, h * .08);
      const sx = w * .07, sy = h * .1, sw = w * .86, sh2 = h * .8;
      const bars = [.3, .52, .42, .7];
      over = rr(sx, sy, sw, sh2, h * .04, 'fi-ink')
        + rr(sx + sw * .08, sy + sh2 * .12, sw * .46, sh2 * .1, sh2 * .05, 'fi-dark')
        + bars.map((b, i) => rr(sx + sw * (.12 + i * .2), sy + sh2 * (.88 - b * .82), sw * .12, sh2 * b * .82, sw * .02, i % 2 ? 'fi-mid' : 'fi-lit')).join('');
    } else if (face === 'audio') {
      body = rrPath(0, 0, w, h, h * .12);
      const n = 21;
      let wave = '';
      for (let i = 0; i < n; i++) {
        const a = .18 + .78 * Math.abs(Math.sin(i * 1.31) * Math.cos(i * .47 + .4));
        const bh = h * .56 * a, bw = w * .026;
        wave += rr(w * .1 + i * (w * .8 / (n - 1)) - bw / 2, h * .5 - bh / 2, bw, bh, bw / 2, 'fi-ink');
      }
      over = wave;
    } else if (face === 'prints') {
      const px = w * .1, py = h * .08, pw = w * .8, ph = h * .86, cx = px + pw / 2, cy = py + ph / 2;
      body = rrPath(px, py, pw, ph, w * .04);
      under = `<path class="fi-back2" d="${rrPath(px, py, pw, ph, w * .04)}" transform="rotate(-9 ${n2(cx)} ${n2(cy)})"/>`
        + `<path class="fi-back1" d="${rrPath(px, py, pw, ph, w * .04)}" transform="rotate(7 ${n2(cx)} ${n2(cy)})"/>`;
      const ix = px + pw * .08, iy = py + pw * .08, iw = pw * .84, ih = ph - pw * .08 - pw * .26;
      over = `<clipPath id="${id}-p">${rr(ix, iy, iw, ih, w * .015, '')}</clipPath>` + rr(ix, iy, iw, ih, w * .015, 'fi-dark')
        + `<g clip-path="url(#${id}-p)">${hills(ix, iy, iw, ih)}</g>`
        // the archive's pull, clipped to the print's top edge
        + rr(cx - w * .045, py - h * .035, w * .09, h * .11, w * .025, 'fi-tab');
      corner = [px, py];
    } else if (face === 'doc') {
      body = pagePath(w, h);
      let lines = rr(w * .12, h * .12, w * .46, h * .045, h * .022, 'fi-ink');
      for (let i = 0; i < 5; i++) lines += rr(w * .12, h * (.23 + i * .06), w * (i === 4 ? .44 : .76), h * .024, h * .012, 'fi-ink fi-soft');
      const bx = w * .12, by = h * .58, bw = w * .76, bh = h * .3;
      over = `<path class="fi-fold" d="${foldPath(w)}"/>` + lines
        + `<clipPath id="${id}-s">${rr(bx, by, bw, bh, w * .03, '')}</clipPath>` + rr(bx, by, bw, bh, w * .03, 'fi-dark')
        + `<g clip-path="url(#${id}-s)">${hills(bx, by, bw, bh)}</g>`;
    } else {
      body = pagePath(w, h);
      const cx = w / 2, tw = w * .075, th = h * .026;
      let teeth = '';
      for (let i = 0, y = h * .02; y < h * .56; i++, y += h * .04) teeth += rr(i % 2 ? cx : cx - tw, y, tw, th, th / 2, 'fi-ink');
      over = `<path class="fi-fold" d="${foldPath(w)}"/>` + rr(cx - w * .01, 0, w * .02, h * .58, w * .01, 'fi-dark') + teeth
        + rr(cx - w * .075, h * .56, w * .15, h * .2, w * .05, 'fi-ink') + rr(cx - w * .035, h * .62, w * .07, h * .09, w * .03, 'fi-dark');
    }
    return { body, over, under, corner };
  }

  // ---- the cards
  const ago = (m) => (m < 12 ? `${count(m, 'month', 'months')} ago` : `${count(Math.floor(m / 12), 'year', 'years')} ago`);
  const cards = FILES.map((f) => {
    const el = document.createElement('button');
    el.type = 'button'; el.className = 'fl-card';
    el.dataset.face = FACE(f);
    el.setAttribute('aria-pressed', 'false');
    el.innerHTML = `<svg class="fl-sheet" aria-hidden="true" focusable="false"></svg>`
      + `<span class="fl-lb" aria-hidden="true"><span class="fl-name"></span><span class="fl-gb"></span><span class="fl-note"></span></span>`
      + `<span class="fl-tick" aria-hidden="true"><i><svg viewBox="0 0 24 24" focusable="false"><use href="#a-check"/></svg></i></span>`
      + `<span class="fl-keep" aria-hidden="true"><svg viewBox="0 0 24 24" focusable="false"><path d="M12 3A4.5 4.5 0 0 1 16.5 7.5V10H17A2 2 0 0 1 19 12V19A2 2 0 0 1 17 21H7A2 2 0 0 1 5 19V12A2 2 0 0 1 7 10H7.5V7.5A4.5 4.5 0 0 1 12 3ZM12 5A2.5 2.5 0 0 0 9.5 7.5V10H14.5V7.5A2.5 2.5 0 0 0 12 5Z" fill="currentColor"/></svg><span class="mk-cap">Stays</span></span>`;
    el.querySelector('.fl-name').textContent = f.name;
    el.querySelector('.fl-gb').textContent = gbs(f.gb);
    const nt = el.querySelector('.fl-note'), op = document.createElement('span');
    op.className = 'fl-note-o'; op.textContent = 'Opened '; nt.append(op, ago(f.months));
    el.style.setProperty('--fl-age', Math.min(1, Math.max(0, (f.months - 10) / 42)).toFixed(2));
    deck.append(el);
    const sp = (x, w, z) => new Spring(x, w, z);
    return {
      f, el, face: FACE(f), sheet: el.querySelector('.fl-sheet'), lb: el.querySelector('.fl-lb'), tick: el.querySelector('.fl-tick'),
      keep: el.querySelector('.fl-keep'),
      x: sp(0, 19, .84), y: sp(0, 19, .84), s: sp(.4, 21, .9), r: sp(0, 17, .8), o: sp(0, 26, 1), lo: sp(1, 26, 1),
      h: sp(0, 34, .72), p: sp(0, 60, 1), at: 0, picked: false, last: {}, bw: 0, bh: 0, corner: [0, 0],
    };
  });
  const byId = new Map(cards.map((c) => [c.f.id, c]));
  const springs = (c) => [c.x, c.y, c.s, c.r, c.o, c.lo, c.h, c.p];

  // ---- sizes, per width of the table
  let W = 0, B = 0, LW = 0, LH = 0, narrow = false, plans = null, H = 0;
  function size() {
    W = stage.clientWidth;
    narrow = W < 600;
    B = Math.round(narrow ? Math.min(118, W * .33) : Math.min(196, W * .205));
    LW = narrow ? 84 : W < 760 ? 116 : 128;
    const A = B * B * 1.25;   // every file has the same area at full size; its face decides its shape
    for (const c of cards) {
      const r = ASPECT[c.face];
      c.bw = Math.sqrt(A / r); c.bh = Math.sqrt(A * r);
      const id = `fl-${c.f.id}`, d = draw(c.f, c.bw, c.bh, id);
      c.corner = d.corner;
      c.sheet.setAttribute('width', n2(c.bw)); c.sheet.setAttribute('height', n2(c.bh));
      c.sheet.setAttribute('viewBox', `0 0 ${n2(c.bw)} ${n2(c.bh)}`);
      c.sheet.style.marginLeft = `${n2(-c.bw / 2)}px`;
      c.sheet.innerHTML = `${d.under}<path class="fl-body" d="${d.body}"/>${d.over}`
        + `<path class="sh-over" fill="url(#fl-sh)" d="${d.body}"/><path class="sh-grain" fill="url(#fl-gr)" d="${d.body}"/>`
        + `<path class="fl-dust" d="${d.body}"/><path class="fl-edge" d="${d.body}"/>`;
      c.el.style.width = `${LW}px`;
    }
    sec.classList.add('fl-measure');
    LH = Math.max(...cards.map((c) => c.lb.offsetHeight)) + 10;
    sec.classList.remove('fl-measure');
    // the table is as tall as the tallest arrangement of all twelve, so a view or a removal never moves the page
    const all = { largest: largest(FILES), old: old(FILES), dupes: dupes(FILES) };
    H = Math.ceil(Math.max(all.largest.h, all.old.h, all.dupes.h));
    stage.style.height = `${H}px`;
    plan();
  }
  // the arrangements of what is on the table now: Largest and Duplicates in the middle of the table, Old from the top
  function plan() {
    const l = live();
    plans = { largest: largest(l), old: old(l), dupes: dupes(l) };
    shift(plans.largest, Math.round((H - plans.largest.h) / 2));
    shift(plans.dupes, Math.round((H - plans.dupes.h) / 2));
    shift(plans.old, 0);
    placeExtras();
  }
  function shift(p, dy) {
    for (const k in p.at) p.at[k].y += dy;
    for (const t of p.tags || []) t.y += dy;
    for (const m of p.marks || []) m.y += dy;
    p.dy = dy;
  }
  const cw = (c, s) => Math.max(c.bw * s, LW);

  // Largest: area follows the size, with a floor so the smallest stays a file; rows, biggest first. A full row
  // spreads its gaps to the width; the last row keeps the row above's gap.
  function largest(list) {
    const FLOOR = narrow ? .42 : .38, G = narrow ? 6 : 18, ROW = narrow ? 16 : 26;
    const sOf = (f) => Math.max(FLOOR, Math.sqrt(f.gb / MAXGB));
    const order = byGb.filter((f) => list.includes(f));
    const rows = [[]]; let used = 0;
    for (const f of order) {
      const row = rows[rows.length - 1], w = cw(byId.get(f.id), sOf(f));
      if (row.length && used + G + w > W) { rows.push([f]); used = w; } else { used += (row.length ? G : 0) + w; row.push(f); }
    }
    const at = {}; let y = 0, gap = G;
    rows.forEach((row, i) => {
      if (!row.length) return;
      const hmax = Math.max(...row.map((f) => byId.get(f.id).bh * sOf(f)));
      const tot = row.reduce((s, f) => s + cw(byId.get(f.id), sOf(f)), 0);
      if (i < rows.length - 1 && row.length > 1) gap = Math.min(G * 3, (W - tot) / (row.length - 1));
      let x = 0; const base = y + hmax;
      for (const f of row) { const w = cw(byId.get(f.id), sOf(f)); at[f.id] = { x: x + w / 2, y: base, s: sOf(f), o: 1, r: 0, lo: 1, z: 20 - rank.get(f.id), on: true }; x += w + gap; }
      y = base + LH + ROW;
    });
    return { at, h: Math.max(0, y - ROW), order: order.map((f) => f.id) };
  }

  // Old: the line of time runs downward at the left, marked Today, 1 year, 2 years, 3 years; each year's files stand
  // in one row beside it, in the order they were last opened. The last row holds three years and more.
  const BINS = [[0, 'Today'], [12, '1 year'], [24, '2 years'], [36, '3 years']];
  function old(list) {
    const at = {}, byM = [...list].sort((a, b) => a.months - b.months || rank.get(a.id) - rank.get(b.id));
    const sOld = narrow ? .4 : .44, sNew = narrow ? .3 : .32;
    const LX = 5, CX = narrow ? 20 : 30, STRIP = 30, ROW = narrow ? 12 : 16;
    const cell = (W - CX) / 4, marks = [];
    let y = 0;
    BINS.forEach(([m0, label], i) => {
      const m1 = i + 1 < BINS.length ? BINS[i + 1][0] : Infinity;
      const row = byM.filter((f) => f.months >= m0 && f.months < m1);
      marks.push({ y, label, m: m0 });
      y += STRIP;
      if (!row.length) { y += 8; return; }
      const sOf = (f) => (f.months >= 12 ? sOld : sNew);
      const hs = Math.max(...row.map((f) => byId.get(f.id).bh * sOf(f)));
      row.forEach((f, j) => {
        const o = f.months >= 12;
        at[f.id] = { x: CX + cell * (j + .5), y: y + hs, s: sOf(f), o: o ? 1 : .38, r: 0, lo: 1, z: o ? 10 : 5, on: o };
      });
      y += hs + LH + ROW;
    });
    return { at, h: y - ROW, marks, lx: LX, cx: CX, end: y - ROW, order: byM.map((f) => f.id) };
  }

  // Duplicates: the copies of one file fanned together; the copy that stays stands behind with a lock, the other
  // in front is offered. The files with no copy fall back, small, in rows below.
  function dupes(list) {
    const at = {}, tags = [], P = (() => {
      const g = new Map();
      for (const f of list) if (f.twin) { if (!g.has(f.twin)) g.set(f.twin, []); g.get(f.twin).push(f); }
      return [...g.values()].filter((x) => x.length > 1).sort((a, b) => b[0].gb - a[0].gb);
    })();
    const inPair = new Set(P.flat().map((f) => f.id));
    const singles = byGb.filter((f) => list.includes(f) && !inPair.has(f.id));
    const PS = narrow ? .46 : .68, SS = narrow ? .28 : .27;
    const TAG = 40;
    const ph = Math.max(0, ...P.flat().map((f) => byId.get(f.id).bh * PS));
    const yP = TAG + ph * 1.1;
    P.forEach((g, i) => {
      // the lock's word reaches left of the copy that stays: keep room for it at the table's edge
      const pad = narrow ? 0 : 56, IW = W - 2 * pad;
      const cx = pad + IW * (i + .5) / Math.max(P.length, 3) + (P.length < 3 ? IW * (3 - P.length) / 6 : 0);
      g.forEach((f, j) => {
        const c = byId.get(f.id), dx = c.bw * PS * (narrow ? .2 : .24);
        at[f.id] = j === 0
          ? { x: cx - dx, y: yP - ph * .1, s: PS * .96, o: 1, r: -6, lo: 0, z: 30, on: false, keep: true }
          : { x: cx + dx * (j === 1 ? 1 : 1.6), y: yP, s: PS, o: 1, r: 3 + 3 * (j - 1), lo: 1, z: 31 + j, on: true };
      });
      tags.push({ x: cx, y: yP - ph * 1.1 - TAG + 6, n: g.length });
    });
    const per = narrow ? 3 : Math.min(6, Math.max(1, singles.length));
    const hS = Math.max(0, ...singles.map((f) => byId.get(f.id).bh * SS));
    const rowH = hS + LH + 12;
    const yS0 = (P.length ? yP + LH + (narrow ? 34 : 48) : 0) + hS;
    singles.forEach((f, i) => {
      const col = i % per, row = Math.floor(i / per);
      at[f.id] = { x: W * (col + .5) / per, y: yS0 + row * rowH, s: SS, o: .3, r: 0, lo: 1, z: 2, on: false };
    });
    const rows = Math.ceil(singles.length / per);
    return { at, tags, h: singles.length ? yS0 + (rows - 1) * rowH + LH : yP + LH, order: [...P.flat(), ...singles].map((f) => f.id) };
  }

  // ---- the parts around the files: the line of time and its marks, the tags over the copies
  const mk = (cls, view, text) => {
    const e = document.createElement('div'); e.className = `fl-x fl-x-${view} ${cls}`;
    if (text != null) { const s = document.createElement('span'); s.textContent = text; e.append(s); }
    extras.append(e); return e;
  };
  const band = mk('fl-band', 'old');
  const bandSay = mk('fl-band-say', 'old', 'Not opened in a year');
  const axis = mk('fl-axis', 'old');
  const ticks = BINS.map(([m, t]) => mk(`fl-t${m === 12 ? ' is-year' : ''}`, 'old', t));
  const tdots = BINS.map(() => mk('fl-dot', 'old'));
  const tags = [0, 1, 2].map(() => mk('fl-tag', 'dupes', ''));
  const put = (e, x, y, w, h) => {
    e.style.left = `${n2(x)}px`; e.style.top = `${n2(y)}px`;
    if (w != null) e.style.width = `${n2(Math.max(0, w))}px`; if (h != null) e.style.height = `${n2(Math.max(0, h))}px`;
  };
  function placeExtras() {
    const o = plans.old, k12 = o.marks.find((k) => k.m === 12);
    put(axis, o.lx - 1, o.marks[0].y + 10, 2, o.end - o.marks[0].y - 10);
    put(band, o.cx - 12, k12.y - 6, W - o.cx + 12, o.end - k12.y + 18);
    put(bandSay, W - 14, k12.y + 4);
    o.marks.forEach((k, i) => { put(ticks[i], o.cx, k.y + 2); put(tdots[i], o.lx, k.y + 10); });
    tags.forEach((t, i) => {
      const p = plans.dupes.tags[i];
      t.classList.toggle('is-off', !p);
      if (p) { put(t, p.x, p.y); t.firstChild.textContent = narrow ? `${p.n} copies` : `${p.n} copies, same contents`; }
    });
  }

  // ---- motion
  let view = 'largest', entered = false, shown = false, mode = 'pick';   // mode: pick, review, done
  const tk = ticker((clock) => {
    let busy = false;
    for (const c of cards) {
      if (clock < c.at) { busy = true; continue; }
      for (const s of springs(c)) if (!s.step()) busy = true;
    }
    return busy;
  }, paint);

  function paint() {
    for (const c of cards) {
      const s = Math.max(.01, c.s.x * (1 + .04 * c.h.x - .05 * c.p.x)), r = c.r.x, L = c.last;
      const tr = `translate3d(${n2(c.x.x - LW / 2)}px,${n2(c.y.x - 3 * c.h.x)}px,0)`;
      if (L.tr !== tr) c.el.style.transform = L.tr = tr;
      const sh = `rotate(${r.toFixed(2)}deg) scale(${s.toFixed(4)})`;
      if (L.sh !== sh) c.sheet.style.transform = L.sh = sh;
      const o = Math.min(1, Math.max(0, c.o.x)).toFixed(3);
      if (L.o !== o) c.el.style.opacity = L.o = o;
      const lo = Math.min(1, Math.max(0, c.lo.x)).toFixed(3);
      if (L.lo !== lo) c.lb.style.opacity = L.lo = lo;
      // the tick and the lock on the body's upper left corner, turned with the sheet
      const a = r * Math.PI / 180, px = (-c.bw / 2 + c.corner[0] + 12) * s, py = (-c.bh + c.corner[1] + 12) * s;
      const tx = px * Math.cos(a) - py * Math.sin(a), ty = px * Math.sin(a) + py * Math.cos(a);
      const tt = `translate(${tx.toFixed(1)}px,${ty.toFixed(1)}px)`;
      if (L.tt !== tt) { c.tick.style.transform = L.tt = tt; c.keep.style.transform = tt; }
    }
  }

  // where every file should be for the current view, mode and picks; `instant` lands at once
  function aim(instant) {
    const p = plans[view];
    for (const c of cards) {
      const t = p.at[c.f.id];
      if (!t) {   // taken off the table: it drops away and stays out of reach
        c.y.to = c.y.to + (gone.has(c.f.id) && !c.out ? 90 : 0); c.o.to = 0; c.s.to = c.s.to * .86; c.out = true;
        c.el.disabled = true; c.el.tabIndex = -1;
        if (instant) for (const s of [c.x, c.y, c.s, c.r, c.o, c.lo]) s.jump(s.to);
        continue;
      }
      c.out = false;
      const dim = mode === 'review' && !c.picked;
      c.x.to = t.x; c.y.to = t.y; c.s.to = t.s; c.r.to = t.r; c.lo.to = t.lo;
      c.o.to = dim ? Math.min(t.o, .28) : t.o;
      if (instant) for (const s of [c.x, c.y, c.s, c.r, c.o, c.lo]) s.jump(s.to);
      c.el.style.zIndex = t.z;
      const can = t.on && mode !== 'review';
      c.el.disabled = !can && !c.picked;
      c.el.classList.toggle('is-off', !t.on);
      c.el.classList.toggle('is-keep', !!t.keep);
      c.el.setAttribute('aria-label', `${c.f.name}, ${gbs(c.f.gb)}, opened ${ago(c.f.months)}${t.keep ? ', the copy that stays' : ''}`);
      c.sheet.style.setProperty('--fl-ew', `${(2.6 / t.s).toFixed(2)}px`);
    }
    const now = document.activeElement;
    deck.append(...p.order.map((id) => byId.get(id).el), ...cards.filter((c) => !p.at[c.f.id]).map((c) => c.el));
    if (now && deck.contains(now) && document.activeElement !== now && !now.disabled) now.focus({ preventScroll: true });
  }
  function stagger() { const t = tk.clock; for (const c of cards) c.at = t + Math.min(rank.get(c.f.id) * 18, 140); }
  const calm = () => still.matches || !shown;
  function move() {
    if (!entered) return;
    if (calm()) { aim(true); paint(); } else { stagger(); aim(false); tk.wake(); }
  }

  // the figure of the view: its list's total, in plain words
  function figure(instant) {
    const V = VIEW[view], l = V.list(), v = sum(l), now = instant || calm();
    setDigits(figN, f1(v), now ? { instant: true } : undefined);
    // under 10 GB the figure has one blank leading position: its ink moves left by one figure, at the moment the
    // old digits are gone (js/digits.js, LAYOUT, 64 ms), so no digit is seen sliding
    const close = () => {
      const d = figN.querySelector('.dg-p');
      figN.style.marginLeft = v < 9.95 && d && figN.digitsSet ? `${-d.offsetWidth}px` : '';
    };
    if (now) close(); else setTimeout(close, 64);
    const t = V.cap(l);
    if (cap.textContent !== t) {
      cap.textContent = t;
      if (!instant && !calm() && cap.animate) cap.animate([{ opacity: 0, transform: 'translateY(6px)' }, { opacity: 1, transform: 'none' }], { duration: 360, easing: 'cubic-bezier(.22,.8,.24,1)' });
    }
  }

  function show(v, byVisitor) {
    if (v === view) return;
    view = v; sec.dataset.view = v;
    vbtns.forEach((b) => { const on = b.dataset.view === v; b.setAttribute('aria-pressed', on); b.tabIndex = on ? 0 : -1; });
    // one view's list at a time: a new view starts with nothing picked
    for (const c of cards) setPick(c, false);
    mode = 'pick';
    figure();
    renderAct();
    move();
    if (byVisitor) { const l = VIEW[v].list(); say.textContent = `${VIEW[v].name}: ${f1(sum(l))} GB ${VIEW[v].cap(l)}.`; }
  }

  // ---- picking, and its end
  const picked = () => cards.filter((c) => c.picked);
  function setPick(c, on) {
    c.picked = on;
    c.el.classList.toggle('is-picked', on); c.el.setAttribute('aria-pressed', on);
  }
  function pick(c) {
    if (mode === 'review') return;
    setPick(c, !c.picked);
    if (mode === 'done') mode = 'pick';
    const l = picked();
    renderAct();
    say.textContent = l.length ? `Picked: ${count(l.length, 'file', 'files')}, ${gbs(sum(l))}.` : 'Nothing picked.';
    if (!still.matches) { c.p.x = 0; c.p.v = -6; c.p.to = 0; tk.wake(); }
  }

  let lastFreed = null;
  const btn = (cls, text, fn) => { const b = document.createElement('button'); b.type = 'button'; b.className = cls; b.textContent = text; b.addEventListener('click', fn); return b; };
  const para = (cls, text) => { const p = document.createElement('p'); p.className = cls; if (text != null) p.textContent = text; return p; };
  function renderAct(focusWhat) {
    act.replaceChildren();
    act.dataset.mode = mode;
    const l = picked();
    if (mode === 'review') {
      const items = [...l].sort((a, b) => b.f.gb - a.f.gb);
      const dup = view === 'dupes';
      act.append(para('fl-a-title', 'Before anything is removed'));
      const fig = para('fl-a-fig'); fig.textContent = `${gbs(sum(items.map((c) => c.f)))} `; const q = document.createElement('span'); q.textContent = 'to remove'; fig.append(q);
      act.append(fig);
      const ul = document.createElement('ul'); ul.className = 'fl-a-list';
      for (const c of items) { const li = document.createElement('li'); const a = document.createElement('span'); a.textContent = c.f.name; const b = document.createElement('span'); b.textContent = gbs(c.f.gb); li.append(a, b); ul.append(li); }
      act.append(ul);
      // the app's sentence (Sources/OortCleanUI/Model/FilesModel.swift, reviewSentence; FilesModel+Duplicates.swift)
      act.append(para('fl-a-say', dup
        ? `One copy of each file stays where it is. ${count(items.length, 'copy is', 'copies are')} deleted for good. This cannot be undone.`
        : `These are your own files. ${count(items.length, 'file is', 'files are')} deleted for good. This cannot be undone.`));
      const row = document.createElement('div'); row.className = 'fl-a-row';
      const no = btn('btn-quiet fl-a-cancel', 'Cancel', () => { mode = 'pick'; renderAct('go'); move(); say.textContent = 'Cancelled. Nothing was removed.'; });
      const yes = btn('fl-a-go is-strong', `Remove ${gbs(sum(items.map((c) => c.f)))}`, remove);
      row.append(no, yes); act.append(row);
      if (focusWhat === 'list') {
        yes.focus({ preventScroll: true });
        // the list is the visitor's next read: bring its foot into view when it opened below the fold
        const r = act.getBoundingClientRect();
        if (r.bottom > innerHeight) scrollBy({ top: r.bottom - innerHeight + 24, behavior: still.matches ? 'auto' : 'smooth' });
      }
      return;
    }
    if (mode === 'done' && lastFreed) {
      act.append(para('fl-a-title', 'Space freed'));
      const fig = para('fl-a-fig'); fig.textContent = `${gbs(lastFreed.gb)} `; const q = document.createElement('span'); q.textContent = 'freed'; fig.append(q);
      act.append(fig);
      act.append(para('fl-a-say', `${count(lastFreed.n, 'item was', 'items were')} deleted for good. This is the sample Mac: nothing on yours was touched.`));
    } else if (l.length) {
      const p = para('fl-a-pk'); p.append('Picked: '); const b = document.createElement('b'); b.textContent = `${count(l.length, 'file', 'files')}, ${gbs(sum(l.map((c) => c.f)))}`; p.append(b);
      act.append(p);
      const go = btn('fl-a-go', 'Remove', () => { mode = 'review'; renderAct('list'); move(); say.textContent = 'Before anything is removed: the list, and that it cannot be undone.'; });
      act.append(go);
      if (focusWhat === 'go') go.focus({ preventScroll: true });
    } else {
      act.append(para('fl-a-hint', view === 'dupes' && !VIEW.dupes.list().length ? 'No copies left to pick.' : 'Press a file to pick it. Nothing goes unless you pick it.'));
    }
    if (gone.size) {
      const back = btn('btn-quiet fl-a-back', 'Put the sample back', putBack);
      const ic = document.createElementNS(NS, 'svg'); ic.setAttribute('viewBox', '0 0 24 24'); ic.setAttribute('aria-hidden', 'true'); ic.classList.add('ic');
      const u = document.createElementNS(NS, 'use'); u.setAttribute('href', '#a-reload'); ic.append(u); back.prepend(ic);
      act.append(back);
      if (focusWhat === 'back') back.focus({ preventScroll: true });
    }
  }
  function remove() {
    const l = picked();
    lastFreed = { gb: sum(l.map((c) => c.f)), n: l.length };
    for (const c of l) { gone.add(c.f.id); setPick(c, false); }
    mode = 'done';
    plan(); figure(); renderAct('back'); move();
    say.textContent = `Space freed: ${gbs(lastFreed.gb)}. ${count(lastFreed.n, 'item was', 'items were')} deleted for good, on the sample Mac only.`;
  }
  function putBack() {
    gone.clear(); lastFreed = null; mode = 'pick';
    for (const c of cards) setPick(c, false);
    plan(); figure();
    // what was removed comes back up from below, to its place
    if (!calm()) for (const c of cards) if (c.out) { const t = plans[view].at[c.f.id]; c.x.jump(t.x); c.y.jump(t.y + 60); c.s.jump(t.s * .86); }
    renderAct(); move();
    sec.querySelector('.fl-v[aria-pressed="true"]').focus({ preventScroll: true });
    say.textContent = 'The sample is back: all twelve files.';
  }

  for (const c of cards) {
    c.el.addEventListener('click', () => pick(c));
    c.el.addEventListener('pointerenter', () => { if (fine.matches && !still.matches && !c.el.disabled) { c.h.to = 1; tk.wake(); } });
    c.el.addEventListener('pointerleave', () => { c.h.to = 0; c.p.to = 0; tk.wake(); });
    c.el.addEventListener('pointerdown', () => { if (!still.matches && !c.el.disabled) { c.p.to = 1; tk.wake(); } });
    c.el.addEventListener('pointerup', () => { c.p.to = 0; tk.wake(); });
  }
  deck.addEventListener('keydown', (e) => {
    const list = [...deck.children].filter((b) => !b.disabled), i = list.indexOf(document.activeElement);
    if (i < 0) return;
    const k = e.key, n = k === 'ArrowRight' || k === 'ArrowDown' ? i + 1 : k === 'ArrowLeft' || k === 'ArrowUp' ? i - 1
      : k === 'Home' ? 0 : k === 'End' ? list.length - 1 : null;
    if (n == null) return;
    e.preventDefault(); list[Math.max(0, Math.min(list.length - 1, n))].focus();
  });
  vbtns.forEach((b, i) => {
    b.addEventListener('click', () => show(b.dataset.view, true));
    b.addEventListener('keydown', (e) => {
      const d = e.key === 'ArrowRight' || e.key === 'ArrowDown' ? 1 : e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 0;
      if (!d) return;
      e.preventDefault();
      const nb = vbtns[(i + d + vbtns.length) % vbtns.length];
      nb.focus(); show(nb.dataset.view, true);
    });
  });

  // the entrance: the files lie in one loose pile, then spread out to Largest, biggest first
  function pile() {
    for (const c of cards) {
      const i = rank.get(c.f.id);
      c.x.jump(W / 2 + ((i * 37) % 60) - 30); c.y.jump(H * .5 + 40 + ((i * 23) % 24));
      c.s.jump(.34); c.r.jump(((i * 47) % 15) - 7); c.o.jump(0); c.lo.jump(0);
      c.el.style.zIndex = 20 - i;
    }
    paint();
  }
  function enter() {
    if (entered) return;
    entered = true; deck.inert = false;
    if (still.matches || held(sec)) { aim(true); paint(); return; }
    stagger(); aim(false); tk.wake();
  }

  // ---- start
  sec.classList.add('fl-js');
  sec.dataset.view = view;
  deck.inert = true;
  size();
  figure(true);
  renderAct();
  pile();
  shown = true;
  let lastW = W;
  new ResizeObserver(() => {
    if (stage.clientWidth === lastW) return;
    lastW = stage.clientWidth;
    size();
    if (entered) { aim(true); for (const c of cards) c.at = 0; paint(); } else pile();
  }).observe(stage);
  inView(stage, (on) => {
    if (on) enter();
    else if (entered) { tk.clear(); for (const c of cards) { for (const s of springs(c)) s.jump(s.to); c.at = 0; } paint(); }
  }, .3);
}
