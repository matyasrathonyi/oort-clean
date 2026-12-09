// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Hero: the disk of a sample Mac, cleaned. One clock drives the box (used line, bar, free label, legend) and the
// hook for the title's chip (--hr-clean on .hr-hero), so they always agree, and almost all of the time nothing moves.
// The app's own sample Mac ("A 256 GB Mac, nearly full"), two decimals, total 245.11 GB. The bar, in this order: Your
// files 112.2, Apps 50.1, macOS and system 39.96 that stays and 4.15 that can go, Developer and tools 18.5 that stays
// and 8.3 that can go, 2.5 that no scan can read, then free: 9.4 GB free, 235.71 used. One step, the clean: the two
// orange parts (12.45 GB, "what can go") go to nothing together; free 21.85, used 223.26.
// Timeline: the full disk rests 1.5 s (3 s on the first pass after load, while the title is read); the step has a
// 1.2 s slot (the orange parts close on the spring a visitor's press uses, at rest in about 0.5 s; the parts to their
// right slide with them as one body, the free part grows, the changing legend sizes brighten; the used number, the
// free label and the sizes change once at the step's start, through digits.js, settled in about 0.5 s, with the
// bar); 6 s of rest at the end; a 1 s reset, and straight into the 1.5 s hold. Loop: 9.7 s. The reset is a dissolve,
// not a rewind: what changes (the bar's parts, the used number, the sizes) fades into the bar's track in 0.35 s, the
// full disk is set while nothing shows (the figures swap instantly), and it fades back in over 0.55 s. Nothing ever
// grows back.
// First paint: before this runs the markup and hero.css draw the full disk (the loop's first frame), so the story
// starts where it begins with no jump. Without scripting, and under reduced motion, hero.css draws the cleaned state
// as a still (as the end state is the point of the box), and under reduced motion this script holds that state too.
//
// The visitor: "Can go" is a toggle button (the legend's last item; a press on either orange part in the bar goes to
// the same control). The first press stops the demo where it is (a step in progress becomes the state it was heading
// for, from where it is and with its speed) and the box is the visitor's. The category has one progress value on a
// spring (0 on the Mac, 1 cleaned) whose target flips with every press, so a press mid-motion turns it round from
// where it is, its speed kept; nothing is queued. The orange parts squash to .97 under the press (narrower, the
// pieces after them following, and shorter towards their centre line) and spring back on release, when the junk goes
// (or comes back). The figures follow through the digit transition, set once per press.
// The motion language: the bar is one rounded track that clips flat segments; every edge sits on a whole device
// pixel and every seam is one GAP wide; a segment keeps its width in whole device pixels while another moves, so
// nothing beside a moving edge jitters; a part that goes to nothing narrows on a critically damped spring (GIVE) and
// its last few pixels close softly (gone()), so it never leaves a sliver and its two seams become one; coming back
// rides CAT, overshoot and all.
// After QUIET ms without input, with the box on screen and no focus in the legend, or when the hero comes back on
// screen, the demo resumes from the visitor's state through the dissolve reset (straight into the hold if the
// visitor's state is the full disk). Reduced motion: no demo, presses land at once.
// The chip's hook: --hr-clean on .hr-hero, from 0 (full disk) to 1 (cleaned), the clean's progress as the box shows
// it (demo and visitor alike; it fades to 0 with the reset's dissolve). Not set while 0.
// Performance: frames only write transforms, opacity and that one property; every length is measured once, on
// resize. One frame loop for the visitor's springs, running only while something moves or a press is held. The demo
// runs only while on screen and while the tab is visible.
// Debug, inert without the query: ?hd=<ms> freezes the demo clock at that moment and exposes window.hdSeek(ms); the
// visitor's springs then run on a frozen clock too, advanced by window.hdStep(ms), and window.hdQuiet() ends the
// visitor's turn as the quiet spell would.

const hero = document.querySelector('.hr-hero');

if (hero && hero.querySelector('.hr-box .hr-bar')) {
  const TOTAL = 245.11, DEC = 2;
  // The bar's segments, in order, on the full disk; GO marks the parts that can go (the one category).
  const SEG = [112.2, 50.1, 39.96, 4.15, 18.5, 8.3, 2.5];
  const GO = [false, false, false, true, false, true, false];
  const NSEG = SEG.length;
  const r2 = (v) => Math.round(v * 100) / 100;
  const restSizes = (v) => SEG.map((s, i) => (GO[i] && v[0] ? 0 : s));
  const usedOf = (s) => r2(s.reduce((a, b) => a + b, 0));         // 235.71, 223.26
  const freeOf = (s) => r2(TOTAL - usedOf(s));                     // 9.40, 21.85
  const sysOf = (s) => r2(s[2] + s[3]), devSizeOf = (s) => r2(s[4] + s[5]);   // 44.11 to 39.96, 26.80 to 18.50
  const TRAVEL = SEG.reduce((a, s, i) => a + (GO[i] ? s : 0), 0); // 12.45
  const GAP = 1;                                     // the seams: 1 px
  const STEP = 1200;
  const SLIDE = 400;                                 // ms: the figures' slides (about one digits.js change)
  const T0 = 1500;                                   // the full disk rests 1.5 s (also the rest after the reset)
  const STEPS = [T0];
  const RESET = STEPS[0] + STEP + 6000, LOOP = RESET + 1000;
  const END = STEPS[0] + STEP + 1500;                // a moment in the final hold: reduced motion
  const FIRST = 3000;                                // the first hold after load (the clock starts at T0 - FIRST)
  // The reset's dissolve, in parts of the reset: out until OUT, the full disk set at CUT, back in from IN.
  const OUT = 0.35, CUT = 0.4, IN = 0.45;
  // The demo's stages as the category (1: cleaned).
  const VEC = [[0], [1]];
  const LASTV = VEC.length - 1;

  // The springs (x'' = stiff (target - x) - damp x'; the visitor's in fixed 1/240 s steps, as in fx.js, the demo's
  // solved exactly, so a frozen clock shows the same frame).
  const H = 1 / 240;
  const CAT = [170, 18];          // the junk coming back: damping ratio .69, at rest in about 0.55 s
  const GIVE = [170, 2 * Math.sqrt(170)];   // the junk going to nothing: the same pull, critically damped (an
                                  // overshoot would have to pass through its neighbour), at rest in about 0.5 s
  const kindOf = (i, to) => (to === 1 ? GIVE : CAT);
  const SQ = [700, 24], SQUASH = 0.03;   // the press: .97, springs back past rest a little on release
  const EASY = [210, 29];         // the figures' slides, the fade back in: critically damped, 0.4 s
  const FADE = 140;               // ms: the free label appearing or leaving (the page's 140 ms ease)
  // A part going to nothing closes softly over its last 2 GONE of the travel (quadratic, its speed reaching 0 with
  // its width) and is closed when its spring is SHUT from the end: a critically damped spring only creeps there, and
  // a segment that crept would show a sliver for many frames (with these, a device pixel for two frames at most).
  const GONE = 0.02, SHUT = 0.01;
  const soft = (y) => (y >= 2 * GONE ? (y - GONE) / (1 - GONE) : y <= 0 ? 0 : (y * y) / (4 * GONE) / (1 - GONE));
  const gone = (y) => soft((y - SHUT) / (1 - SHUT));
  // Sizes for category progress x (0 on the Mac, 1 cleaned; overshoot included).
  const sizesOf = (x) => SEG.map((s, i) => (GO[i] ? s * gone(1 - x[0]) : s));
  // The step response of a spring from rest at 0 towards 1, after t s: [x, x' per s].
  function response([stiff, damp], t) {
    if (t <= 0) return [0, 0];
    const w = Math.sqrt(stiff), z = damp / (2 * w), a = z * w, ex = Math.exp(-a * t);
    if (z >= 0.9999) return [1 - (1 + w * t) * ex, w * w * t * ex];
    const wd = w * Math.sqrt(1 - z * z);
    return [1 - ex * (Math.cos(wd * t) + (a / wd) * Math.sin(wd * t)), ex * ((w * w) / wd) * Math.sin(wd * t)];
  }
  // Still moving (for the sizes' emphasis): further than .01 from rest, or faster than .1 a second.
  const busy = (x, v, to) => Math.abs(to - x) > 0.01 || Math.abs(v) > 0.1;
  // The category's spring is done once it is within 1.5 device pixels of rest and slower than 30 device pixels a
  // second (in its own travel at this bar's width): its last lobe would only flicker one pixel across a rounding
  // edge, long after the motion has been seen to end.
  const devOf = () => TRAVEL * ((Math.round(M.W * M.dpr) - NSEG) / TOTAL);
  const done = (i, x, v, to) => Math.abs(to - x) * devOf(i) < 1.5 && Math.abs(v) * devOf(i) < 30;
  // The place swap's progress: the share of the junk's width that has gone, so "Freed" arrives as the parts close.
  const swapK = (x) => clamp01(1 - gone(1 - x));
  const FX = [220, 18, 1.35], PRESS_MIN = 120, PRESS_MAX = 600;   // fx.js's contract for the legend icon
  const QUIET = 8000;

  // --ease from base.css: cubic-bezier(.22, .8, .24, 1), solved for y at x.
  const bz = (a, b) => (s) => 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s;
  const bx = bz(0.22, 0.24), by = bz(0.8, 1);
  function ease(x) {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    let lo = 0, hi = 1, s = x;
    for (let i = 0; i < 24; i++) { s = (lo + hi) / 2; if (bx(s) < x) lo = s; else hi = s; }
    return by(s);
  }
  const clamp01 = (x) => Math.min(1, Math.max(0, x));
  const smooth = (a, b, x) => { const u = clamp01((x - a) / (b - a)); return u * u * (3 - 2 * u); };
  const lerp = (a, b, x) => a + (b - a) * x;

  // Where the demo's clock is: from state A to state B, the category's progress x and speed v (per s), raw progress
  // raw (of the step's slot), the running step; from and to are the stages. In the reset's dissolve, before the cut,
  // the state shown is the visitor's (dz) when the demo resumes from it, else the end state.
  let dz = null;
  const still1 = (A) => ({ x: A.slice(), v: [0] });
  function phase(t) {
    if (t >= RESET) {
      const x = clamp01((t - RESET) / (LOOP - RESET)), pre = x < CUT, s = pre ? LASTV : 0;
      const dim = x < IN ? 1 - smooth(0, OUT, x) : smooth(IN, 1, x);
      const A = pre && dz ? dz : VEC[s];
      return { A, B: A, from: s, to: s, ...still1(A), raw: 0, step: -1, dim, cut: true, dz: pre && dz };
    }
    for (let i = STEPS.length - 1; i >= 0; i--) {
      if (t >= STEPS[i]) {
        const raw = (t - STEPS[i]) / STEP;
        if (raw >= 1) return { A: VEC[i + 1], B: VEC[i + 1], from: i + 1, to: i + 1, ...still1(VEC[i + 1]), raw: 0, step: -1 };
        const [e, de] = response(kindOf(0, 1), t / 1000 - STEPS[i] / 1000);
        const A = VEC[i], B = VEC[i + 1];
        return { A, B, from: i, to: i + 1, x: A.map((a, j) => lerp(a, B[j], e)), v: A.map((a, j) => (B[j] - a) * de), raw, step: i };
      }
    }
    return { A: VEC[0], B: VEC[0], from: 0, to: 0, ...still1(VEC[0]), raw: 0, step: -1 };
  }

  const q = (s) => hero.querySelector(s);
  // The legend's five items, in the bar's order: Your files, Apps, macOS and system, Developer and tools, Can go.
  // ITEM_CAT: the category whose motion changes an item (its size lights while it changes), -1 for none.
  const items = [1, 2, 3, 4, 5].map((n) => q('.hr-box .hr-i' + n));
  const ITEM_CAT = [-1, -1, 0, 0, 0];
  const swaps = [items[4].querySelector('.hr-sw')];  // by category
  const legend = q('.hr-legend');
  const btns = [items[4].querySelector('button')];
  const icons = [items[4].querySelector('.hr-ic')];
  const say = q('.hr-say');

  let last = {}, F = null;
  function put(key, e, prop, val) {
    if (!e || last[key] === val) return;
    last[key] = val;
    if (prop === 'textContent') e.textContent = val;
    else if (prop === 'class') e.classList.toggle(val.split(':')[0], val.endsWith(':1'));
    else if (prop.startsWith('--')) { if (val) e.style.setProperty(prop, val); else e.style.removeProperty(prop); }
    else e.style[prop] = val;
  }

  // ---- The bar: seven flat segments, the free part and the free label, all placed with transforms.
  const box = q('.hr-bar');
  const segs = [...box.querySelectorAll('.hr-seg')];
  const freep = q('.hr-freep'), flab = q('.hr-flab');

  // ---- The figures: the used number, the free label and the two sizes that change. Each is a data-digits figure:
  // the shared number transition (digits.js) changes only the digits that change, with no clipping window. hero.js
  // only says when: once per step, at the step's start, the same moment the bar starts to move (and once per press).
  // Blank leading positions keep the width of a figure (data-digits-int), so the layout never changes with the value;
  // the free label slides over the same 0.4 s the digits take, so a figure gaining a digit (9.40 to 21.85) never
  // jumps. The legend sizes keep their length (44.11 to 39.96, 26.80 to 18.50), so they need no slide. digits.js is
  // not imported: if it has not run, the fallback writes the plain text.
  const setDigits = (el, v, o) => el.digitsSet ? el.digitsSet(v, o)
    : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v);
  const usedN = q('.hr-used .hr-num'), labN = q('.hr-flab .hr-num');
  const sysN = items[2].querySelector('.hr-num'), devN = items[3].querySelector('.hr-num');
  // what changes, and so what the reset's dissolve fades (the free label fades with them, in its own opacity)
  const fading = () => [...segs, freep, usedN, ...items.slice(2).map((it) => it.querySelector('.hr-size'))];
  // The digits of a value, one per position, '' for a blank leading position (9.40 in two integer positions:
  // ['', '9', '4', '0']).
  const digits = (v, n) => v.toFixed(DEC).replace('.', '').padStart(n + DEC, ' ').split('').map((c) => c.trim());
  const blanks = (d) => d.findIndex((x) => x);
  const blanksOf = (el, v) => (el.digitsSet ? blanks(digits(v, +el.dataset.digitsInt)) : 0);
  // How many blank leading positions a figure has (eased between two values), and the first position that shows a
  // glyph (while the digits change, the leftmost of both values). Without digits.js the text has no blank positions.
  function lead(el, va, vb, e) {
    if (!el.digitsSet) return { cells: 0, first: 0 };
    const n = +el.dataset.digitsInt, da = digits(va, n), db = digits(vb, n);
    const first = e > 0 && e < 1 ? Math.min(blanks(da), blanks(db)) : blanks(e >= 1 ? db : da);
    return { cells: lerp(blanks(da), blanks(db), e), first };
  }
  // The width of one figure position in a figure's own type, measured with a hidden probe (on resize only).
  function figW(el) {
    const s = document.createElement('span');
    s.textContent = '0';
    Object.assign(s.style, { position: 'absolute', visibility: 'hidden', fontVariantNumeric: 'tabular-nums' });
    el.append(s);
    const w = s.getBoundingClientRect().width;
    s.remove();
    return w;
  }

  // ---- Measured once per resize: the bar's width and height, the free label's width, and the width of one figure in
  // the label.
  let M = null;
  function measure() {
    M = {
      W: box.clientWidth,
      Hb: box.clientHeight,
      dpr: window.devicePixelRatio || 1,
      s3: parseFloat(getComputedStyle(hero).getPropertyValue('--s3')) || 12,
      labW: flab.getBoundingClientRect().width,
      labCell: figW(labN),
    };
    last = {};
  }

  // The bar, in whole device pixels: each segment's width is its share of the width left after the seven seams,
  // rounded on its own, so a segment whose size does not change keeps its exact width while another moves; each
  // segment starts where the one before it ended plus its seam, so every seam is exactly one GAP and the pieces right
  // of a moving edge move as one body. A seam follows each segment and closes with the segment's last GAP of width,
  // so a segment that reaches zero leaves no stub and its two seams become one. The free part is what is left.
  // place() gives each segment's [x0, x1] and where the free part starts (.free), in css px.
  function place(sizes) {
    const { W, dpr } = M, Wd = Math.round(W * dpr), G = Math.max(1, Math.round(GAP * dpr));
    const k = (Wd - NSEG * G) / TOTAL;
    const at = [];
    let x = 0;
    sizes.forEach((s, i) => {
      const wf = Math.max(0, s * k), w = Math.round(wf);
      at[i] = [x / dpr, (x + w) / dpr];
      x += w + Math.round(G * Math.min(1, wf / G));
    });
    at.free = Math.min(x, Wd) / dpr;
    return at;
  }
  // Draws the bar; sq: the category's squash (0 at rest). A squashed part is a little narrower (the pieces after it
  // follow as one body, so the seams stay one GAP and the left end keeps the track's corner) and a little shorter,
  // towards its centre line.
  function layoutBox(sizes, sq = [0]) {
    const W = M.W, at = place(sizes.map((s, i) => (GO[i] ? s * (1 - SQUASH * sq[0]) : s)));
    sizes.forEach((s, i) => {
      const [x0, x1] = at[i], qq = GO[i] ? SQUASH * sq[0] : 0, sx = `scaleX(${((x1 - x0) / W).toFixed(5)})`;
      put('b' + i, segs[i], 'transform', Math.abs(qq) < 1e-4 ? `translateX(${x0}px) ${sx}`
        : `translate(${x0}px,${((M.Hb * qq) / 2).toFixed(2)}px) ${sx} scaleY(${(1 - qq).toFixed(4)})`);
    });
    const f0 = at.free;
    put('bf', freep, 'transform', `translateX(${f0}px) scaleX(${((W - f0) / W).toFixed(5)})`);
    return f0;
  }
  // Whether the free label fits in the free part with --s3 to spare on both sides, counting a leading digit that is
  // still changing at its left; and where it goes (centred on its ink).
  function labelAt(f0, l) {
    const ink = M.labW - l.cells * M.labCell, over = (l.cells - l.first) * M.labCell;
    return { fits: (M.W - f0 - ink) / 2 - over - M.s3 >= 0, x: (f0 + M.W) / 2 - (M.labW - ink) - ink / 2 };
  }

  // ---- What the demo and the visitor share: the free label, the legend's emphasis and place swap, the chip's hook,
  // the dissolve. o: f0 (where the free part starts), lab ({ cells, first }), labOp (the free label's fade, 0 to 1),
  // k (the place swap, by category), on (by category: still changing), clean (the hook's value), dim.
  function paintRest(o) {
    const dv = o.dim >= 1 ? '' : o.dim.toFixed(3);
    (F ||= fading()).forEach((el, i) => put('d' + i, el, 'opacity', dv));
    // The free label: centred on its ink in the free part (blank leading positions sit at its left); it fades in over
    // FADE once it fits (labelAt) and out when it stops fitting, so it never pops in while the bar moves fast.
    put('lx', flab, 'transform', `translateX(${labelAt(o.f0, o.lab).x.toFixed(2)}px)`);
    put('lo', flab, 'opacity', (o.dim * ease(o.labOp)).toFixed(3));
    // Can go: the size leaves a short way up and fades, "Freed" arrives from a short way below and clears, in the
    // same cell (so the width never changes), with no clipping window.
    swaps.forEach((sw, i) => {
      if (!sw) return;
      const k = o.k[i];
      put('sa' + i, sw.firstElementChild, 'transform', `translateY(${(-0.24 * k).toFixed(4)}em)`);
      put('so' + i, sw.firstElementChild, 'opacity', (1 - smooth(0, 0.55, k)).toFixed(3));
      put('sb' + i, sw.lastElementChild, 'transform', `translateY(${(0.24 * (1 - k)).toFixed(4)}em)`);
      put('sp' + i, sw.lastElementChild, 'opacity', smooth(0.35, 1, k).toFixed(3));
    });
    // Emphasis: the sizes of the items that change brighten to white while they change.
    items.forEach((it, j) => put('on' + j, it, 'class', 'hr-on:' + (ITEM_CAT[j] >= 0 && o.on[ITEM_CAT[j]] ? 1 : 0)));
    // The chip's hook.
    put('hc', hero, '--hr-clean', o.clean > 1e-4 ? o.clean.toFixed(4) : '');
  }

  // The figures and the control's state for a state (category). Instant on the first paint, in the reset (nothing
  // shows then), under ?hd (so every frozen state is exact; with ?dg-t as well, digits.js plays its own frozen clock)
  // and under reduced motion.
  const fig = { used: -1, free: -1, sys: -1, dev: -1 };
  function figures(vec, instant) {
    const s = restSizes(vec), o = instant || still.matches || (frozen && !dgPin) ? { instant: true } : undefined;
    const used = usedOf(s), free = freeOf(s), sys = sysOf(s), dev = devSizeOf(s);
    if (used !== fig.used) setDigits(usedN, free, o);   // the top line says what is free, as the app's own line does; right aligned
    if (free !== fig.free) setDigits(labN, free, o);
    if (sys !== fig.sys) setDigits(sysN, sys, o);
    if (dev !== fig.dev) setDigits(devN, dev, o);
    Object.assign(fig, { used, free, sys, dev });
    btns.forEach((b, i) => {
      b.setAttribute('aria-pressed', vec[i] ? 'true' : 'false');
      b.setAttribute('aria-label', vec[i] ? 'Put the junk back' : 'Clean the junk');
    });
  }

  // ---- The demo.
  let shown = '';                      // the state the figures show
  const seen = { lab: 0, labOp: 0, dim: 1 };   // what the demo last drew (for a takeover)
  // The demo's bar and figures at clock t, without drawing. The free label's slide takes the first 0.4 s of the move:
  // as long as digits.js takes to change a digit, so a figure is never crisp while it still drifts.
  function geo(t) {
    const p = phase(t);
    if (p.from !== p.to && p.x.every((x, i) => done(i, x, p.v[i], p.B[i]))) Object.assign(p, { x: p.B.slice(), v: [0] });
    const moving = p.from !== p.to;
    const sizes = p.dz ? restSizes(p.dz) : moving && p.x.some((x, i) => x !== p.B[i]) ? sizesOf(p.x) : restSizes(moving ? p.B : p.A);
    const er = moving ? ease(clamp01((p.raw * STEP) / SLIDE)) : 0;
    const A = restSizes(p.A), B = restSizes(p.B);
    const lab = lead(labN, freeOf(A), freeOf(B), er);
    return { p, sizes, lab, f0: place(sizes).free };
  }
  // The free label's fade at clock t: 0 while it does not fit, rising over FADE from the moment it began to fit.
  function labFade(t, g) {
    if (!labelAt(g.f0, g.lab).fits) return 0;
    for (let d = 4; d <= FADE; d += 4) {
      const h = geo(t - d);
      if (!labelAt(h.f0, h.lab).fits) return (d - 2) / FADE;
    }
    return 1;
  }
  function render(t) {
    if (!M) measure();
    if (!M.W) return;
    const g = geo(t), p = g.p;
    const f0 = layoutBox(g.sizes);
    // The figures change once per step, when it starts (and once in the reset).
    const key = p.B.join('');
    if (key !== shown) { figures(p.B, !shown || p.cut); shown = key; }
    // The place swap rides the category's own progress, so "Freed" arrives as the parts close.
    const k = p.x.map(swapK);
    const dim = p.dim ?? 1, labOp = labFade(t, g);
    paintRest({ f0, lab: g.lab, labOp, k, on: p.x.map((x, i) => p.step === 0 && busy(x, p.v[i], p.B[i])),
      clean: clamp01(p.x[0]) * dim, dim });
    Object.assign(seen, { lab: g.lab.cells, labOp, dim, p });
  }

  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const fine = matchMedia('(hover: hover) and (pointer: fine)');
  const query = new URLSearchParams(location.search), pin = query.get('hd');
  const frozen = pin !== null && pin !== '' && isFinite(+pin);
  const dgPin = query.has('dg-t');
  hero.classList.add('hr-js');          // hero.css's static states (full disk; cleaned) give way to the clock
  // A fresh load starts at the full disk and holds it for FIRST; ?hd keeps the loop's own clock (0 is the full disk).
  let t = frozen ? ((+pin % LOOP) + LOOP) % LOOP : still.matches ? END : T0 - FIRST;
  let prev = 0, raf = 0, nap = 0, onScreen = false, boxOnScreen = false;

  // Between moves nothing changes, so no frames run: the clock sleeps until the next move begins.
  const MOVES = [...STEPS, RESET];
  function frame(now) {
    t += Math.min(64, now - prev);      // a long frame never skips a phase
    prev = now;
    if (t >= LOOP) { t -= LOOP; dz = null; }
    render(t);
    const p = phase(t);
    if (p.from === p.to && t < RESET) {
      const next = MOVES.find((m) => m > t);
      raf = 0;
      nap = setTimeout(() => { nap = 0; t = next; prev = performance.now(); raf = requestAnimationFrame(frame); }, next - t);
      return;
    }
    raf = requestAnimationFrame(frame);
  }
  const running = () => raf || nap;
  function halt() {
    // keep the clock where it is: a nap ends at its move, so stopping during one moves t to now
    if (nap) { clearTimeout(nap); nap = 0; }
    if (raf) { cancelAnimationFrame(raf); raf = 0; }
  }
  function update() {
    if (V.on) return;
    const run = onScreen && !document.hidden && !still.matches && !frozen;
    if (run && !running()) { prev = performance.now(); raf = requestAnimationFrame(frame); }
    if (!run && running()) halt();
    if (still.matches && !frozen) { t = END; render(t); }
  }

  // ---- The visitor.
  const spring = ([stiff, damp], x = 0) => ({ x, v: 0, to: x, stiff, damp });
  function stepSpring(s, softer) {
    s.v += (s.stiff * (s.to - s.x) - (softer ? s.damp * FX[2] : s.damp) * s.v) * H;
    s.x += s.v * H;
    if (Math.abs(s.to - s.x) < 1e-3 && Math.abs(s.v) < 1e-2) { s.x = s.to; s.v = 0; }
  }
  const restful = (s) => s.x === s.to && s.v === 0;
  const V = {
    on: false,                                     // the visitor owns the box
    cat: [spring(CAT)],                            // 0 on the Mac, 1 cleaned
    sq: [spring(SQ)],                              // the press squash
    ic: [{ ...spring(FX), soft: false }],          // the icon's --fx-p
    lab: spring(EASY),                             // the free label's blank leading positions (its slide)
    labFirst: 0,
    dim: spring(EASY, 1),
    press: [null], hoverSeg: [false], hoverBtn: [false],
    labOp: 0, labFit: false,                       // the free label's fade (linear, eased when drawn) and whether it fits
    back: false,
  };
  let vt = 0;                                      // the frozen clock under ?hd
  const now = () => (frozen ? vt : performance.now());
  const targets = () => V.cat.map((s) => s.to);

  function pressGoal(i, tNow) {
    const p = V.press[i];
    if (!p) return { sq: 0, ic: V.hoverSeg[i] || V.hoverBtn[i] ? 1 : 0 };
    const held = tNow - p.at < PRESS_MIN || !p.up;
    if (!held) { V.press[i] = null; return pressGoal(i, tNow); }
    return { sq: 1, ic: tNow - p.at < PRESS_MAX ? 2 : V.hoverSeg[i] || V.hoverBtn[i] ? 1 : 0 };
  }

  function advance(n) {
    const tNow = now();
    for (let i = 0; i < V.cat.length; i++) {
      const g = pressGoal(i, tNow);
      V.sq[i].to = g.sq;
      const ic = V.ic[i];
      if (ic.to !== g.ic) { ic.soft = g.ic < ic.to; ic.to = g.ic; }
    }
    for (let s = 0; s < n; s++) {
      V.ic.forEach((ic) => stepSpring(ic, ic.soft));
      if (!V.on) continue;
      V.cat.forEach((c, i) => { stepSpring(c); if (c.v && done(i, c.x, c.v, c.to)) { c.x = c.to; c.v = 0; } });
      V.sq.forEach((c) => stepSpring(c));
      [V.lab, V.dim].forEach((c) => stepSpring(c));
    }
    // the free label's fade: towards shown while it fits, at 1 / FADE a ms
    if (V.on) V.labOp = clamp01(V.labOp + (V.labFit ? 1 : -1) * (n * H * 1000) / FADE);
  }
  const moving = () => V.press.some(Boolean) || !V.ic.every(restful)
    || (V.on && (![...V.cat, ...V.sq, V.lab, V.dim].every(restful) || V.labOp !== (V.labFit ? 1 : 0)));

  function drawVisitor() {
    if (!M) measure();
    if (!M.W) return;
    const x = V.cat.map((c) => c.x);
    const f0 = layoutBox(V.cat.every(restful) ? restSizes(x) : sizesOf(x), V.sq.map((s) => s.x));
    const settled = (s) => Math.abs(s.to - s.x) < 0.01;
    const lab = { cells: V.lab.x, first: settled(V.lab) ? V.lab.to : V.labFirst };
    const fit = labelAt(f0, lab).fits;
    if (fit !== V.labFit) { V.labFit = fit; wake(); }
    const dim = clamp01(V.dim.x);
    paintRest({
      f0,
      lab,
      labOp: V.labOp,
      k: x.map(swapK),
      on: V.cat.map((c) => busy(c.x, c.v, c.to)),
      clean: clamp01(x[0]) * dim,
      dim,
    });
  }
  function drawIcons() {
    icons.forEach((el, i) => {
      const s = V.ic[i];
      put('fx' + i, el, '--fx-p', s.x === 0 && s.to === 0 ? '' : s.x.toFixed(4));
    });
  }
  function paint() { drawIcons(); if (V.on) drawVisitor(); }

  let praf = 0, plast = 0, pacc = 0;
  function pframe(ts) {
    pacc += Math.min((ts - plast) / 1000, 1 / 20);
    plast = ts;
    const n = Math.floor(pacc / H);
    pacc -= n * H;
    advance(n);
    paint();
    praf = moving() ? requestAnimationFrame(pframe) : 0;
  }
  function wake() {
    if (frozen) { advance(0); paint(); return; }
    if (!praf) { plast = performance.now(); pacc = 0; praf = requestAnimationFrame(pframe); }
  }

  // The demo stops where it is: the category starts from the state shown, moving as the demo moved it, towards the
  // state it was heading for; the dissolve (if any) fades back in from where it is.
  function takeOver() {
    if (V.on) return;
    halt();
    V.on = true; dz = null;
    const p = still.matches && !frozen ? phase(END) : phase(t);
    if (!seen.p) render(t);
    V.cat.forEach((c, i) => { c.x = p.x[i]; c.v = p.v[i]; c.to = p.B[i]; [c.stiff, c.damp] = kindOf(i, c.to); });
    const B = restSizes(p.B);
    V.lab.x = seen.lab; V.lab.v = 0; V.lab.to = blanksOf(labN, freeOf(B)); V.labFirst = Math.min(Math.floor(seen.lab), V.lab.to);
    V.dim.x = seen.dim; V.dim.v = 0; V.dim.to = 1;
    V.labOp = seen.labOp; V.labFit = seen.labOp > 0;
    if (still.matches) settle();
  }
  function settle() {
    [...V.cat, ...V.sq, V.lab, V.dim, ...V.ic].forEach((s) => { s.x = s.to; s.v = 0; });
    V.labOp = V.labFit ? 1 : 0;
  }

  // A press: the orange parts squash and the icon takes its press pose while held (at least PRESS_MIN).
  function pressDown(i, id) {
    takeOver();
    if (!still.matches) V.press[i] = { id, at: now(), up: false };
    input();
    wake();
  }
  function pressUp(id) {
    let hit = false;
    V.press.forEach((p) => { if (p && p.id === id && !p.up) { p.up = true; hit = true; } });
    if (hit) wake();
  }
  // The press itself: the category's target flips; the figures follow at once (through the digits).
  function toggle(i) {
    takeOver();
    const c = V.cat[i], prevFree = fig.free;
    c.to = c.to ? 0 : 1;
    [c.stiff, c.damp] = kindOf(i, c.to);
    figures(targets());
    V.labFirst = Math.min(blanksOf(labN, prevFree), blanksOf(labN, fig.free));
    V.lab.to = blanksOf(labN, fig.free);
    announce();
    input();
    if (still.matches) settle();
    wake();
    if (still.matches) paint();
  }

  // The polite summary for assistive technology: once a burst of presses ends.
  let sayT = 0;
  function announce() {
    clearTimeout(sayT);
    sayT = setTimeout(() => { say.textContent = `${fig.used.toFixed(DEC)} GB of ${TOTAL.toFixed(DEC)} GB used, ${fig.free.toFixed(DEC)} GB free.`; }, 400);
  }

  // The quiet spell: the demo comes back after QUIET ms without input, with the box on screen and no focus in the
  // legend (a keyboard or screen reader visitor is still there), and when the hero comes back on screen.
  let quietT = 0;
  function input() {
    if (frozen || still.matches) return;
    clearTimeout(quietT);
    quietT = setTimeout(quiet, QUIET);
  }
  function quiet() {
    if (!V.on) return;
    if (!boxOnScreen || document.hidden || legend.contains(document.activeElement) || moving()) { input(); return; }
    resume();
  }
  function resume() {
    if (!V.on || still.matches) return;
    clearTimeout(quietT);
    settle();
    V.press = [null];
    V.on = false; V.back = false;
    const vec = targets();
    shown = vec.join('');
    if (vec.some(Boolean)) { dz = vec; t = RESET; } else { dz = null; t = 0; }
    render(t);
    wake();
    update();
  }

  // ---- Input. The legend item is the control; an orange part forwards its press to it.
  btns.forEach((b, i) => {
    b.addEventListener('pointerdown', (e) => { if (e.isPrimary && e.button === 0) pressDown(i, e.pointerId); });
    b.addEventListener('click', () => toggle(i));
    b.addEventListener('keydown', (e) => { if ((e.key === 'Enter' || e.key === ' ') && !e.repeat) pressDown(i, 'key'); });
    b.addEventListener('keyup', () => pressUp('key'));
    b.addEventListener('blur', () => pressUp('key'));
  });
  const goSegs = segs.filter((s, i) => GO[i]);
  let segPress = null;
  goSegs.forEach((s) => {
    s.addEventListener('pointerdown', (e) => {
      if (!e.isPrimary || e.button !== 0 || !hero.classList.contains('hr-js')) return;
      s.setPointerCapture?.(e.pointerId);
      segPress = { i: 0, id: e.pointerId };
      pressDown(0, e.pointerId);
    });
    s.addEventListener('pointerup', (e) => {
      if (!segPress || segPress.id !== e.pointerId) return;
      const r = box.getBoundingClientRect(), k = segPress.i, m = 12;
      segPress = null;
      pressUp(e.pointerId);
      if (e.clientX > r.left - m && e.clientX < r.right + m && e.clientY > r.top - m && e.clientY < r.bottom + m) toggle(k);
    });
    s.addEventListener('pointercancel', (e) => { if (segPress && segPress.id === e.pointerId) { segPress = null; pressUp(e.pointerId); } });
  });
  document.addEventListener('pointerup', (e) => pressUp(e.pointerId), true);
  document.addEventListener('pointercancel', (e) => pressUp(e.pointerId), true);
  // Hover (fine pointers): the icon takes its hover pose; the colours are hero.css's.
  const hov = (list, i, on) => (e) => {
    if (on && (e.pointerType === 'touch' || !fine.matches || still.matches)) return;
    list[i] = on;
    if (V.on) input();
    wake();
  };
  goSegs.forEach((s) => {
    s.addEventListener('pointerenter', hov(V.hoverSeg, 0, true));
    s.addEventListener('pointerleave', hov(V.hoverSeg, 0, false));
  });
  btns.forEach((b, i) => {
    b.addEventListener('pointerenter', hov(V.hoverBtn, i, true));
    b.addEventListener('pointerleave', hov(V.hoverBtn, i, false));
  });

  render(t);
  legend.removeAttribute('inert');
  // Lengths depend on the box's width and on the figures' widths (digits.js may upgrade them after this ran).
  const ro = new ResizeObserver(() => { measure(); if (V.on) drawVisitor(); else render(t); });
  [box, flab].forEach((e) => ro.observe(e));
  if (frozen) {
    window.hdSeek = (ms) => { t = ms; render(t); };
    window.hdStep = (ms) => { vt += ms; advance(Math.round(ms / 1000 / H)); paint(); };
    window.hdQuiet = resume;
  }
  new IntersectionObserver((list) => {
    onScreen = list[list.length - 1].isIntersecting;
    if (V.on && !onScreen) V.back = true;
    if (V.on && onScreen && V.back) resume();
    update();
  }).observe(hero);
  new IntersectionObserver((list) => { boxOnScreen = list[list.length - 1].isIntersecting; }).observe(q('.hr-box'));
  document.addEventListener('visibilitychange', update);
  still.addEventListener('change', () => { if (still.matches && V.on) { settle(); paint(); } update(); });
}
