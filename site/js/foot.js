// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The footer's statement: "Get your space back" gives way under the hand. Found, not announced: no role, no
// tab stop, no cursor, no hint; the heading's own text stays the plain sentence (for assistive technology and for
// copying) and keeps the layout, painted transparent, while an aria-hidden layer draws every letter as its own span
// at the exact place the shaped line gives it (measured with a Range, so kerning is kept), moved by transform only.
//
// The model: each line is a soft body lying between two walls, the left and right edges of the content box. It is
// worked out in ink space, so the shapes can never touch: the line is a chain of elements, each with a rest length
// and a give (how much of it can close): the room between a line's end and a wall (it closes first; it only exists
// where a line is shorter than the box, the phone's second line), word spaces (up to 85 percent of their ink gap),
// the gaps inside words (up to .03em, never closer than .015em of ink), and the letters themselves (up to 60 percent
// of their ink width: a letter narrows towards .4 of its width only at infinite pressure). Each element closes as
// give * x / (1 + x), x = pressure * weight / stiffness, with the stiffness rising from the free room (.12) to word
// spaces (1), letter gaps (10) and letters (120): so as the push grows, first the room and the word spaces close, then
// the letter gaps, then the letters narrow, blended into one another. The weight leans the pressure towards the wall
// being pushed (exp(gamma (t - 1)), t from the hand, 0, to that wall, 1), so the letters nearest the wall are the
// narrowest (the profile leans on the letters and the gaps inside words; word spaces and free room close evenly).
// A push: the grabbed point (anywhere: inside a letter, a gap or a space) moves with the hand by D. The side ahead of
// the hand closes by exactly D, so its far end stays at its wall; the pressure that does it is solved for each frame.
// The side behind follows the hand and its gaps open by a hair (at most 35 percent of D in all), so the push reads as
// mass moving from one side to the other. Everything is laid out from the hand outwards, so no letter ever crosses a
// wall or another letter, whatever D, pressure or pinch. D is the hand's travel through a rubber band whose limit is
// the side's whole give: D = C r / (C + r): 1:1 at first, then ever stiffer, never a stop (the hand always still moves
// it a little, at any distance, also outside the window).
// A narrowed letter answers like something soft: it grows a little taller, up and down about the line's centre line
// (scaleY 1 + .22 (1 - scaleX)). Its weight is not changed: the weight axis would change the glyph's advance and need a layout per frame.
// A press: the line pinches at the finger (the gaps near it close by up to 55 percent of their give, the letters
// under it narrow by up to 8 percent, both fading over a few letters), for at least PRESS_MIN ms.
// Release: D springs home on the page's spring (stiffness 220 as in fx.js, damping ratio .76: one small overshoot,
// which reads as the body swinging briefly against the other wall, and no second wobble), starting with the hand's
// speed, so a flick carries into the squeeze and the bounce. At the same moment the pressure profile turns from the
// wall towards the hand (gamma from 1.2 to -1.0 on a fast spring): the letters nearest the wall widen first and the
// release runs through the line as one wave. At rest every inline transform is removed: the letters stand exactly
// where the plain text puts them.
// A push up or down presses one dent into the line under the hand (see dent()): a bell of the line's x, zero beyond
// 2.4em each side; the letters in it move along it (at most .3em), flatten (to no less than .72), widen (at most 6
// percent, taken up by the dent's own gaps) and lean with its slope (at most 7 degrees); nothing outside it moves. It
// springs home on the same spring as the sideways push. A diagonal push is the sideways squeeze with the dent on top.
// Two lines (phones): the hand moves the line it is on; the other line answers with 35 percent of the push on a
// softer spring, so it arrives a beat later.
// A press during the bounce catches the line where it is and pushes on from there; its pinch slides over to the new
// point.
// One frame loop (fixed 1/240 s steps), only while something moves or a press is held; transforms only, nothing in
// it reads layout. Touch: a vertical move scrolls the page (touch-action: pan-y; the browser then cancels the pointer,
// which lets go); a sideways move squeezes. One pointer at a time. Reduced motion: none of this runs, the plain text stays.
// Debug: ?ft-speed=0.1 plays it at 10 percent; ?ft-hold=0.3,400,120 freezes the first line as if pressed at 30 percent
// of the content width and pushed 400 px to the right (negative: to the left) and 120 px down (optional; negative: up).
const title = document.getElementById('ft-title');
if (title && !matchMedia('(prefers-reduced-motion: reduce)').matches) init(title);

function init(title) {
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const query = new URLSearchParams(location.search);
  const speed = Math.min(1, Math.max(.01, +(query.get('ft-speed') || 1)));
  const holdQ = (query.get('ft-hold') || '').split(',').map(Number);
  const frozen = (holdQ.length === 2 || holdQ.length === 3) && holdQ.every(Number.isFinite);

  const PRESS_MIN = 120;
  const SXMIN = .4;                                         // a letter's asymptote (never reached)
  const MIN_INK = .015, GAP_GIVE = .03, WORD_GIVE = .85;     // em; share of a word space's ink gap
  const K = { free: .12, word: 1, gap: 10, let: 120 };         // stiffness per kind: the order of the stages
  const STRETCH = { word: .12, gap: .012 };                  // behind the hand: share of a space, em for a letter gap
  const STRETCH_MAX = .35;                                   // all the opening behind, at most this share of D
  const PINCH = .55, PINCH_LET = .08, REACH = 2.4, REACH_LET = 1.1;   // the press at the finger (gaps, letters; em)
  const SY = .22;                                            // a narrowed letter swells (up and down) by this share
  const C_REF = .5;                                          // em: the scale of the vertical state (bounded, for its spring)
  // the dent of a vertical push: reach (em, each side of the hand), depth at the hand (em, the rubber band's limit),
  // the flattening and the widening at the hand (shares, at an infinite push), the tilt's cap, and how much of a gap
  // inside the dent may close to make room for the widening (word spaces a fifth, letter gaps half of what is above
  // the ink minimum)
  const DENT = { reach: 2.4, depth: .3, flat: .28, widen: .06, tilt: 7 * Math.PI / 180, word: .2, gap: .5 };
  const GAMMA_HOLD = 1.2, GAMMA_BACK = -1;                   // the pressure profile: towards the wall, the hand
  const FOLLOW = .35;                                        // the other line's share of the push
  const RAMP = 40;                                           // ms: the hand letting go
  const H = 1 / 240;
  const SPRING = { stiff: 220, damp: 2 * .76 * Math.sqrt(220) };   // the push coming home
  const FOLLOWER = { stiff: 130, damp: 2 * .85 * Math.sqrt(130) }; // the other line: softer, a beat later
  const PINCHS = { stiff: 700, damp: 2 * .76 * Math.sqrt(700) };   // the pinch
  const GAMMAS = { stiff: 900, damp: 2 * Math.sqrt(900) };         // the profile's turn
  const CENTRE = { stiff: 600, damp: 2 * Math.sqrt(600) };         // a second press moving the pinch

  const layer = document.createElement('span');
  layer.className = 'ft-glyphs';
  layer.setAttribute('aria-hidden', 'true');
  title.append(layer);

  let lines = [], fs = 16, width = 0;

  // ---- measured once per build (fonts, width)
  const build = () => {
    const box = title.getBoundingClientRect();
    width = box.width;
    const cs = getComputedStyle(title);
    fs = parseFloat(cs.fontSize);
    const ctx = document.createElement('canvas').getContext('2d');
    ctx.font = `${cs.fontWeight} ${fs}px ${cs.fontFamily}`;
    // the line's centre line: half the x-height above the baseline, one for every letter, so a squeezed stretch
    // swells above the cap line and below the baseline alike and the letters keep a common middle
    const xh = ctx.measureText('x').actualBoundingBoxAscent;
    const wrap = title.parentElement.getBoundingClientRect();
    const wallL = wrap.left - box.left, wallR = wrap.right - box.left;
    layer.textContent = '';
    const byLine = new Map();
    const walker = document.createTreeWalker(title, NodeFilter.SHOW_TEXT, { acceptNode: (n) => (layer.contains(n) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT) });
    const range = document.createRange();
    let space = false;
    const made = [];   // measured first, added together after the loop: no layout between two letters
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const s = n.data;
      for (let i = 0; i < s.length; i++) {
        if (/\s/.test(s[i])) { space = true; continue; }
        range.setStart(n, i); range.setEnd(n, i + 1);
        const r = range.getBoundingClientRect();
        const m = ctx.measureText(s[i]);
        const el = document.createElement('span');
        el.className = 'ft-ch';
        el.textContent = s[i];
        const l = r.left - box.left, top = r.top - box.top;
        el.style.left = `${l.toFixed(3)}px`;
        el.style.top = `${top.toFixed(3)}px`;
        const inkL = -m.actualBoundingBoxLeft, inkR = m.actualBoundingBoxRight;
        const base = m.fontBoundingBoxAscent, mid = base - xh / 2;   // in the span: the baseline and the centre line
        el.style.transformOrigin = `${((inkL + inkR) / 2).toFixed(2)}px ${mid.toFixed(2)}px`;   // ink centre, centre line
        made.push(el);
        const key = Math.round(top);
        if (!byLine.has(key)) { byLine.set(key, { letters: [], top, bottom: r.bottom - box.top }); space = false; }
        byLine.get(key).letters.push({ el, a: l + inkL, w: Math.max(.5, inkR - inkL), ws: space, out: '' });
        space = false;
      }
    }
    layer.append(...made);
    lines = [...byLine.values()].sort((a, b) => a.top - b.top).map((ln) => prepare(ln, wallL, wallR));
    title.classList.add('ft-live');
  };

  // a line's chain of elements in ink space, wall to wall
  function prepare(ln, wallL, wallR) {
    const L = ln.letters, els = [];
    const left = Math.min(wallL, L[0].a), right = Math.max(wallR, L[L.length - 1].a + L[L.length - 1].w);
    const push = (kind, a, b, li = -1) => {
      // a gap may be negative (a kerned pair whose ink already overlaps, like k and e): it keeps its length and has
      // no give, so the chain always spans exactly wall to wall
      const len = kind === 'gap' || kind === 'word' ? b - a : Math.max(0, b - a);
      let G = 0, T = 0;
      if (kind === 'free') G = len;
      else if (kind === 'let') G = len * (1 - SXMIN);
      else if (kind === 'word') { G = Math.max(0, len - MIN_INK * fs) * WORD_GIVE; T = len * STRETCH.word; }
      else { G = Math.min(Math.max(0, len - MIN_INK * fs), GAP_GIVE * fs); T = STRETCH.gap * fs; }
      els.push({ kind, a, b: a + len, len, G, T, K: K[kind], li });
    };
    push('free', left, L[0].a);
    L.forEach((c, i) => {
      if (i) push(c.ws ? 'word' : 'gap', L[i - 1].a + L[i - 1].w, c.a);
      push('let', c.a, c.a + c.w, i);
    });
    push('free', L[L.length - 1].a + L[L.length - 1].w, right);
    return { ...ln, els, left, right, inkL: L[0].a, inkR: L[L.length - 1].a + L[L.length - 1].w,
      P: 0, sides: null, D: 0, vD: 0, q: 0, vq: 0, g: GAMMA_HOLD, vg: 0, gT: GAMMA_HOLD, active: false,
      c: 0, cT: 0, vc: 0, rel: -1, V: 0, vV: 0, vs: 1,
      nl: L.map(() => 0), nw: L.map(() => 0), uB: new Float64Array(2 * L.length) };
  }

  // a gesture at x (ink space): the elements split at the hand into the side to its right and the side to its left,
  // each ordered from the hand outwards
  function grab(ln, x) {
    x = Math.min(ln.right, Math.max(ln.left, x));
    const E = ln.els;
    let k = E.findIndex((e) => x >= e.a && x <= e.b);
    if (k < 0) k = x < E[0].a ? 0 : E.length - 1;
    const e = E[k], f = e.len ? (x - e.a) / e.len : 0;
    const part = (s, from, len) => ({ ...e, a: from, b: from + len, len, G: e.G * s, T: e.T * s });
    const R = [part(1 - f, x, e.b - x), ...E.slice(k + 1)].map((el) => ({ ...el }));
    const Lf = [part(f, e.a, x - e.a), ...E.slice(0, k).reverse()].map((el) => ({ ...el }));
    const side = (list, span) => {
      for (const el of list) { el.d = Math.abs((el.a + el.b) / 2 - x); el.t = span > 0 ? Math.min(1, el.d / span) : 0; }
      return { list, C: list.reduce((s, el) => s + el.G, 0) };
    };
    ln.P = x; ln.c = ln.cT = x; ln.vc = 0;
    ln.sides = { R: side(R, ln.right - x), L: side(Lf, x - ln.left), split: k };
  }

  // the rubber band: travel r (px) of the hand to the push D, with the side's whole give C as its limit
  const giveOf = (ln, r) => (r >= 0 ? ln.sides.R.C : ln.sides.L.C) * .999;
  const rub = (r, ln) => {
    const C = giveOf(ln, r);
    return C > 0 ? (C * r) / (C + Math.abs(r)) : 0;
  };
  const unrub = (D, ln) => {
    const C = giveOf(ln, D);
    const a = Math.min(Math.abs(D), C * .995);
    return C > 0 ? Math.sign(D) * (C * a) / (C - a) : 0;
  };
  // a push past the soft edge of the give (from a spring's momentum) is eased back into it, never cut
  const soften = (ln) => {
    const C = giveOf(ln, ln.D), u = Math.abs(ln.D), knee = .8 * C;
    if (u <= knee || C <= 0) { if (C <= 0) { ln.D = 0; ln.vD = 0; } return; }
    const room = C - knee, v = knee + room * (1 - Math.exp(-(u - knee) / room));
    ln.vD *= Math.exp(-(u - knee) / room);
    ln.D = Math.sign(ln.D) * v;
  };

  // ---- the vertical give: one dent under the hand. The hand's vertical travel is kept as V = C_REF ry / (C_REF +
  // |ry|) (bounded, so a spring on it can never run away). The dent is a raised cosine of the line's x, centred on the
  // hand and DENT.reach em wide on each side, exactly 0 beyond: prof(x) = (1 + cos(pi d / reach)) / 2. Every quantity
  // of a letter is that profile times one amount: its offset A prof (A = depth ry / (depth + |ry|): 1:1 at first, then
  // ever stiffer, never a stop), its flattening flat f prof and its widening widen f prof (f = |ry| / (depth + |ry|),
  // from 0 towards 1), its tilt the slope of the offset at its centre (capped softly at DENT.tilt). The widening is
  // taken up inside the dent by its own gaps (on each side of the hand: the gaps there close in proportion to the
  // profile, never more than their share), so the line outside the dent does not move at all, and if those gaps
  // cannot take it all, the letters on that side widen less. In the release the spring's single overshoot past rest
  // makes the letters a hair taller and narrower instead (f < 0): a rebound, then the plain text.
  // the dent's amounts from the line's V: the offset at the hand A (px) and f (0 to 1; below 0 in the rebound)
  const amounts = (ln) => {
    const cr = C_REF * fs, V = ln.V;
    const ry = Math.abs(V) < 1e-6 ? 0 : (cr * V) / (cr - Math.min(Math.abs(V), cr * .999));
    const dv = DENT.depth * fs;
    return { A: (dv * ry) / (dv + Math.abs(ry)), f: (Math.abs(ry) / (dv + Math.abs(ry))) * (Math.sign(ry) === ln.vs ? 1 : -1) };
  };
  function dent(ln) {
    const L = ln.letters, n = L.length, uB = ln.uB;
    const { A, f } = amounts(ln);
    if (Math.abs(A) < 1e-3) return null;
    const R = DENT.reach * fs, X = ln.c + ln.D;
    const prof = (x) => { const d = Math.abs(x - X); return d < R ? .5 * (1 + Math.cos(Math.PI * d / R)) : 0; };
    // the elements in order: letter i is element 2i, the gap before it element 2i - 1
    const x0 = (j) => (j & 1 ? ln.nl[(j - 1) >> 1] + ln.nw[(j - 1) >> 1] : ln.nl[j >> 1]);
    const x1 = (j) => (j & 1 ? ln.nl[(j + 1) >> 1] : ln.nl[j >> 1] + ln.nw[j >> 1]);
    const m = 2 * n - 1;
    const e = new Float64Array(m), cap = new Float64Array(m);   // a letter's strain; a gap's room (px)
    let ER = 0, EL = 0, CR = 0, CL = 0, k = -1;
    for (let j = 0; j < m; j++) {
      const a = x0(j), b = x1(j), len = b - a, p = prof((a + b) / 2);
      if (j & 1) {
        const room = L[(j + 1) >> 1].ws ? DENT.word * Math.max(0, len) : DENT.gap * Math.max(0, len - MIN_INK * fs);
        cap[j] = room * p;
      } else e[j] = DENT.widen * f * p;
      if (k < 0 && X <= b) k = j;
      const fr = len > 0 ? Math.min(1, Math.max(0, (b - X) / len)) : (X <= a ? 1 : 0);
      if (j & 1) { CR += cap[j] * fr; CL += cap[j] * (1 - fr); } else { ER += e[j] * len * fr; EL += e[j] * len * (1 - fr); }
    }
    if (k < 0) k = m;   // the hand beyond the line's end: all of it is on its left
    // per side: the gaps close by lam of their room; if the room is short, the letters widen by kk of their share
    const side = (E, C) => { if (Math.abs(E) < 1e-9) return [0, 1]; if (C <= 0) return [0, 0];
      return Math.abs(E) <= C ? [E / C, 1] : [Math.sign(E), C / Math.abs(E)]; };
    const [lamR, kR] = side(ER, CR), [lamL, kL] = side(EL, CL);
    const strain = (j, right) => {
      const len = x1(j) - x0(j);
      if (j & 1) return len > 0 ? -(right ? lamR : lamL) * cap[j] / len : 0;
      return e[j] * (right ? kR : kL);
    };
    // the shift u(x) = integral of the strain from the hand: uB[j] at the start of element j, uB[j + 1] at its end
    if (k < m) {
      const a = x0(k), b = x1(k), len = b - a, t = len > 0 ? Math.min(len, Math.max(0, X - a)) : 0;
      uB[k] = -strain(k, false) * t; uB[k + 1] = strain(k, true) * (len - t);
      for (let j = k + 1; j < m; j++) uB[j + 1] = uB[j] + strain(j, true) * (x1(j) - x0(j));
      for (let j = k - 1; j >= 0; j--) uB[j] = uB[j + 1] - strain(j, false) * (x1(j) - x0(j));
    } else { uB[m] = 0; for (let j = m - 1; j >= 0; j--) uB[j] = uB[j + 1] - strain(j, false) * (x1(j) - x0(j)); }
    const slope = (x) => { const d = x - X; return Math.abs(d) < R ? -.5 * (Math.PI / R) * Math.sin(Math.PI * d / R) : 0; };
    const out = [];
    for (let i = 0; i < n; i++) {
      const l = ln.nl[i] + uB[2 * i], r = ln.nl[i] + ln.nw[i] + uB[2 * i + 1], cx = (l + r) / 2, p = prof(cx);
      const th = Math.atan(A * slope(cx));
      out.push({ l, w: r - l, oy: A * p, fl: 1 - DENT.flat * f * p, rot: DENT.tilt * Math.tanh(th / DENT.tilt) });
    }
    return out;
  }

  // ---- the layout: a pure function of the line's P, D, V, pinch and profile
  const closeOf = (el, p, wgt) => { if (el.G <= 0) return 0; const x = (p * wgt) / el.K; return (el.G * x) / (1 + x); };
  function layout(ln) {
    const L = ln.letters, { R, L: Ls } = ln.sides, D = ln.D;
    const ahead = D >= 0 ? R : Ls, behind = D >= 0 ? Ls : R, need = Math.abs(D);
    const g = ln.g;
    // the profile leans on the letters and their gaps; word spaces and free room close evenly, so they go first
    for (const el of ahead.list) el.wg = el.kind === 'let' || el.kind === 'gap' ? Math.exp(g * (el.t - 1)) : 1;
    // a vertical push takes over from the press's pinch: it fades as the dent deepens (none of this without one), so
    // the word spaces under the hand stay open
    const pq = ln.q * (1 - Math.abs(amounts(ln).f));
    const pinch = (el) => {
      if (pq === 0 || el.kind === 'free') return 0;
      if (el.kind === 'let') return Math.exp(-((el.d / (REACH_LET * fs)) ** 2)) * pq * PINCH_LET * el.len;
      return Math.exp(-((el.d / (REACH * fs)) ** 2)) * pq * PINCH * el.G;
    };
    // the pinch is centred on c (a second press moves it there on a spring; normally c is the hand's point)
    for (const el of ahead.list) { el.d = Math.abs((el.a + el.b) / 2 - ln.c); el.sh = pinch(el); }
    for (const el of behind.list) { el.d = Math.abs((el.a + el.b) / 2 - ln.c); el.sh = pinch(el); }
    // what an element ahead closes at pressure pp: its own give, plus the pinch on what is left of it
    const shut = (el, pp) => { const c = closeOf(el, pp, el.wg); return c + (el.G > 0 ? el.sh * (1 - c / el.G) : 0); };
    // solve the pressure that closes the side ahead by exactly |D| (the pinch counts towards it, so under a push
    // the far end stays at its wall; a press alone pulls it in a little)
    let p = 0;
    if (need > 1e-4 && ahead.C > 0) {
      let lo = 0, hi = 1;
      const sum = (pp) => { let s = 0; for (const el of ahead.list) s += shut(el, pp); return s; };
      if (sum(0) >= need) hi = 0;
      while (sum(hi) < need && hi < 1e12) hi *= 4;
      for (let it = 0; it < 48; it++) { const mid = (lo + hi) / 2; if (sum(mid) < need) lo = mid; else hi = mid; }
      p = (lo + hi) / 2;
    }
    // the opening behind
    let sRaw = 0;
    for (const el of behind.list) { el.st = el.T > 0 ? closeOf({ G: el.T, K: el.K }, p * .6, 1) : 0; sRaw += el.st; }
    const sk = sRaw > 0 ? Math.min(1, (STRETCH_MAX * need) / sRaw) : 0;
    // lay both sides out from the hand
    const Hx = ln.P + D;
    const walk = (list, dir, comp) => {
      let x = Hx;
      for (const el of list) {
        let len;
        if (comp) len = el.len - shut(el, p);
        else len = el.len + el.st * sk - el.sh;
        if (el.kind === 'let' || el.kind === 'free') len = Math.max(0, len);
        if (el.li >= 0) {
          if (dir > 0) { if (el === list[0]) ln.nw[el.li] += len; else { ln.nl[el.li] = x; ln.nw[el.li] = len; } }
          else if (el === list[0]) { ln.nl[el.li] = x - len; ln.nw[el.li] += len; }
          else { ln.nl[el.li] = x - len; ln.nw[el.li] = len; }
        }
        x += dir * len;
      }
    };
    ln.nw.fill(0);
    // the split letter (if the hand is in one) gets its left part from the left walk, its right part from the right
    walk(Ls.list, -1, D < 0);
    walk(R.list, 1, D >= 0);
    // the sideways squeeze is done: a narrowed letter swells up and down about the centre line; then the vertical
    // dent goes on top (its own shift, flattening, widening and tilt; zero outside its reach)
    const sw = L.map((c, i) => 1 + SY * (1 - ln.nw[i] / c.w));
    const dn = dent(ln);
    for (let i = 0; i < L.length; i++) {
      const c = L[i], d = dn && dn[i];
      const l = d ? d.l : ln.nl[i], w = d ? d.w : ln.nw[i];
      const dx = l + w / 2 - (c.a + c.w / 2), sx = w / c.w, sy = sw[i] * (d ? d.fl : 1);
      const ty = d ? d.oy : 0, rot = d ? d.rot : 0;
      const out = Math.abs(dx) < .01 && Math.abs(ty) < .01 && Math.abs(sx - 1) < 1e-4 && Math.abs(sy - 1) < 1e-4 && Math.abs(rot) < 1e-4 ? ''
        : `translate3d(${dx.toFixed(2)}px,${ty.toFixed(2)}px,0)${Math.abs(rot) >= 1e-4 ? ` rotate(${rot.toFixed(4)}rad)` : ''} scale(${sx.toFixed(4)},${sy.toFixed(4)})`;
      if (out !== c.out) { c.out = out; c.el.style.transform = out; }
    }
  }
  const clear = (ln) => { for (const c of ln.letters) if (c.out) { c.out = ''; c.el.style.transform = ''; } };

  // ---- the gesture and the springs
  let press = null;   // { id, line, x0, y0, r0, at, up, lastD, lastT }
  let raf = 0, last = 0;
  const other = (ln) => lines.find((o) => o !== ln);

  const startLine = (ln, x) => { if (!ln.active) { grab(ln, x); ln.D = ln.vD = ln.V = ln.vV = 0; ln.g = GAMMA_HOLD; ln.vg = 0; } ln.active = true; };

  const step = (dt, now) => {
    for (const ln of lines) {
      if (!ln.active) continue;
      const held = press && press.line === ln && (!press.up || now - press.at < PRESS_MIN);
      const lead = press && press.line === ln;
      // the pinch
      const qT = held ? 1 : 0;
      // (critically damped on the way home, and never below 0: a negative pinch would push the ends past the walls)
      ln.vq += (PINCHS.stiff * (qT - ln.q) - (qT ? PINCHS.damp : 2 * Math.sqrt(PINCHS.stiff)) * ln.vq) * dt;
      ln.q = Math.max(0, ln.q + ln.vq * dt);
      if (ln.q === 0 && ln.vq < 0) ln.vq = 0;
      // the pinch's centre
      ln.vc += (CENTRE.stiff * (ln.cT - ln.c) - CENTRE.damp * ln.vc) * dt; ln.c += ln.vc * dt;
      // the profile
      ln.vg += (GAMMAS.stiff * (ln.gT - ln.g) - GAMMAS.damp * ln.vg) * dt; ln.g += ln.vg * dt;
      // the push: the hand's line follows the hand exactly while held
      if (lead && !press.up) continue;
      let target = 0, targetV = 0, S = SPRING;
      if (!lead) {
        const hand = lines.find((o) => o !== ln && press && press.line === o && !press.up);
        if (hand) {
          const u = FOLLOW * hand.D;
          const C = giveOf(ln, u);
          target = C > 0 ? (C * u) / (C + Math.abs(u)) : 0;
          targetV = FOLLOW * hand.V;
          if (Math.abs(targetV) > 1e-3) ln.vs = Math.sign(targetV);
        }
        if (ln.follower) S = FOLLOWER;
      }
      // the hand lets go over RAMP ms, not in one frame: the pull builds up (no jerk), the hand's speed carries on
      const u = ln.rel >= 0 ? Math.min(1, (now - ln.rel) / RAMP) : 1, ramp = u * u * (3 - 2 * u);
      ln.vD += (S.stiff * ramp * (target - ln.D) - S.damp * ln.vD) * dt;
      ln.D += ln.vD * dt;
      soften(ln);
      // the vertical: the same spring, the same single small overshoot (a rebound, see dent())
      ln.vV += (S.stiff * ramp * (targetV - ln.V) - S.damp * ln.vV) * dt;
      ln.V += ln.vV * dt;
      { const cr = C_REF * fs * .999, a = Math.abs(ln.V), knee = .8 * cr;
        if (a > knee) { const room = cr - knee; ln.vV *= Math.exp(-(a - knee) / room); ln.V = Math.sign(ln.V) * (knee + room * (1 - Math.exp(-(a - knee) / room))); } }
    }
  };

  const atRest = (ln) => Math.abs(ln.D) < .02 && Math.abs(ln.vD) < 2 && Math.abs(ln.q) < 2e-3 && Math.abs(ln.vq) < .05
    && Math.abs(ln.V) < .01 && Math.abs(ln.vV) < 1
    && !press;   // while a press lasts, the other line stays awake to answer it

  const frame = (now) => {
    let dt = Math.min(.05, (now - last) / 1000) * speed;
    last = now;
    if (press && press.up && now - press.at >= PRESS_MIN) press = null;
    // the hand's line: exactly under the hand; its speed kept for the release
    if (press && !press.up) {
      const ln = press.line, cr = C_REF * fs, ry = press.ry0 + press.dy;
      const V = (cr * ry) / (cr + Math.abs(ry));
      if (Math.abs(V) > 1e-3) ln.vs = Math.sign(V);
      const span = Math.max(1e-3, (now - press.lastT) / 1000);
      const vNew = now > press.lastT ? ln.vV * .35 + ((V - ln.V) / span) * .65 : ln.vV;
      ln.V = V; ln.vV = vNew;
      const D = rub(press.r0 + press.dx, ln);
      if (now > press.lastT) { ln.vD = ln.vD * .35 + ((D - ln.D) / span) * .65; press.lastT = now; }
      ln.D = D;
    }
    let tt = now - dt * 1000 / speed;
    while (dt > 1e-6) { const h = Math.min(H, dt); dt -= h; tt += h * 1000 / speed; step(h, tt); }
    let more = !!press;
    for (const ln of lines) {
      if (!ln.active) continue;
      if (atRest(ln)) { ln.active = false; ln.D = ln.vD = ln.q = ln.vq = ln.V = ln.vV = 0; ln.g = ln.gT = GAMMA_HOLD; ln.vg = 0; ln.follower = false; clear(ln); continue; }
      layout(ln);
      more = true;
    }
    raf = more ? requestAnimationFrame(frame) : 0;
    if (!more && pending) rebuild();
  };
  const run = () => { if (!raf) { last = performance.now(); raf = requestAnimationFrame(frame); } };

  const lineAt = (y) => {
    const mid = (ln) => (ln.top + ln.bottom) / 2;
    return lines.find((ln) => y >= ln.top && y <= ln.bottom) || lines.reduce((a, b) => (Math.abs(y - mid(a)) < Math.abs(y - mid(b)) ? a : b));
  };

  title.addEventListener('pointerdown', (e) => {
    if (frozen || reduce.matches || (press && !press.up) || (e.pointerType === 'mouse' && e.button !== 0) || !lines.length) return;
    const box = title.getBoundingClientRect();
    const ln = lineAt(e.clientY - box.top), x = e.clientX - box.left;
    // a line still moving is caught where it is: the push goes on from its present D, and the pinch slides to the
    // new point (a fresh grab only when it is at rest, so nothing ever jumps)
    const caught = ln.active;
    if (!caught) startLine(ln, x);
    else ln.cT = Math.min(ln.right, Math.max(ln.left, x));
    ln.gT = GAMMA_HOLD;
    for (const o of lines) o.rel = -1;
    const r0 = caught ? unrub(ln.D, ln) : 0;
    const cr = C_REF * fs, ry0 = caught ? (cr * ln.V) / (cr - Math.min(Math.abs(ln.V), cr * .999)) : 0;
    if (caught) { ln.vD = 0; ln.vV = 0; }
    for (const o of lines) if (o !== ln) { if (!o.active) startLine(o, Math.min(o.inkR, Math.max(o.inkL, x))); o.follower = true; o.gT = GAMMA_HOLD; }
    press = { id: e.pointerId, line: ln, x0: e.clientX, y0: e.clientY, r0, ry0, dx: 0, dy: 0, at: performance.now(), up: false, lastT: performance.now() };
    if (e.pointerType === 'mouse') e.preventDefault();          // no text selection
    try { title.setPointerCapture(e.pointerId); } catch { /* synthetic pointers */ }
    run();
  });
  title.addEventListener('pointermove', (e) => {
    if (!press || e.pointerId !== press.id || press.up) return;
    // both parts move the line. On touch a vertical swipe is the browser's (pan-y): it scrolls the page and cancels
    // the pointer, which lets go; only what it delivers before that squeezes. Never preventDefault here.
    press.dx = e.clientX - press.x0;
    press.dy = e.clientY - press.y0;
    run();
  });
  const release = (e) => {
    if (!press || (e && e.pointerId !== press.id) || press.up) return;
    press.up = true;
    for (const ln of lines) if (ln.active) { ln.gT = GAMMA_BACK; ln.rel = performance.now(); }   // the wave: the wall side lets go first
    try { title.releasePointerCapture(e ? e.pointerId : press.id); } catch { /* already released */ }
    run();
  };
  title.addEventListener('pointerup', release);
  title.addEventListener('pointercancel', release);
  title.addEventListener('lostpointercapture', release);
  window.addEventListener('blur', () => release(null));
  // a press whose statement leaves the view (a scroll with the other hand or the keyboard) or whose document is
  // hidden lets go as a release would: the same spring home, so the statement is never left squeezed off screen, and
  // the frame loop stops by itself once it is at rest (a hidden document gets no frames; the release finishes when
  // it is shown again)
  document.addEventListener('visibilitychange', () => { if (document.hidden) release(null); });
  new IntersectionObserver((es) => { if (!es[es.length - 1].isIntersecting) release(null); }).observe(title);

  // ?ft-hold: a still of the first line pressed at a point and pushed
  const hold = () => {
    if (!frozen || !lines.length) return;
    const ln = lines[0];
    grab(ln, ln.left + holdQ[0] * (ln.right - ln.left));
    const cr = C_REF * fs, dy = holdQ[2] || 0;
    ln.V = (cr * dy) / (cr + Math.abs(dy)); ln.vs = Math.sign(dy) || 1; ln.q = 1; ln.g = GAMMA_HOLD;
    ln.D = rub(holdQ[1], ln); layout(ln);
    for (const o of lines) if (o !== ln) {
      grab(o, Math.min(o.inkR, Math.max(o.inkL, ln.P)));
      o.V = FOLLOW * ln.V; o.vs = ln.vs; o.q = 0; o.g = GAMMA_HOLD;
      const u = FOLLOW * ln.D, C = giveOf(o, u);
      o.D = C > 0 ? (C * u) / (C + Math.abs(u)) : 0;
      layout(o);
    }
  };

  // build after the fonts, and again when the width changes (new positions, maybe new lines); a build waits for the
  // line to come to rest, so nothing jumps under the hand
  let queued = 0, pending = false;
  const rebuild = () => {
    if (press || lines.some((ln) => ln.active)) { pending = true; return; }
    pending = false; cancelAnimationFrame(raf); raf = 0; build(); hold();
  };
  const widthChanged = () => Math.abs(title.getBoundingClientRect().width - width) > .5;
  document.fonts.ready.then(() => {
    build(); hold();
    new ResizeObserver(() => {
      if (queued) return;
      queued = requestAnimationFrame(() => {
        queued = 0;
        if (!widthChanged()) return;
        // the width changed: the old places are wrong, so a gesture in progress ends here
        press = null;
        for (const ln of lines) { ln.active = false; ln.D = ln.vD = ln.q = ln.vq = ln.V = ln.vV = 0; }
        rebuild();
      });
    }).observe(title);
    document.fonts.addEventListener('loadingdone', rebuild);
  });
}
