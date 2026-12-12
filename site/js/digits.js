// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// digits.js: the one number transition of the page (shared). A digit that changes goes out of focus on film: it
// moves a short way in the direction of the change while it blurs, dissolves into fine grain and fades; the new
// digit arrives from the other side, clears out of the grain into sharpness and settles on a soft spring. Only the
// digits that change move, right to left with a small stagger. Nothing is clipped: there is no window, so there is no
// edge where a digit is cut.
//
// ---- API -------------------------------------------------------------------------------------------------------
// Markup: the figure is an element whose text is the plain, formatted value, marked data-digits.
//     <span class="hr-num" data-digits data-digits-int="3" data-digits-dec="2">235.71</span>
//   data-digits-int  minimum integer positions (default: as many as the text has). Missing leading digits are blank
//                    positions: they keep the width of a figure and show nothing. A value with more integer
//                    digits than positions grows the figure (no animation).
//   data-digits-dec  decimals (default: as many as the text has). Numbers are written with toFixed(dec).
//   Every other character ("." or a unit inside the element) is static and never moves. Put units outside.
// Set a value (number, or a string already formatted the same way):
//     el.digitsSet(223.26)                  animate the positions that change; direction from the values
//     el.digitsSet(223.26, { dir: -1 })     force the direction: 1 rising (old digits leave upward), -1 falling
//     el.digitsSet(223.26, { instant: true }) no animation (a reset, a loop's first frame, a scrub jump)
//     el.digitsSet(223.26, { last: true })  the final value of a running count: every position that changes plays
//                                           its change in full, and every position that swapped crisply in the
//                                           last FAST ms settles once where it is (see "Counts")
//   Read: el.digitsSettled (true when nothing moves), el.digitsValue (the value as written, blanks trimmed).
// A section must not import this file (each module is its own script) and must not depend on script order. Use
// this one-line fallback, which simply writes the text if digits.js has not run yet:
//     const setDigits = (el, v, o) => el.digitsSet ? el.digitsSet(v, o)
//       : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v);
// When digits.js runs later it upgrades the element from whatever text it holds.
//
// ---- What it builds ----------------------------------------------------------------------------------------------
// Each digit becomes an inline span (.dg-p) holding its character as plain text, so layout, shaping, baseline and
// advance stay those of the plain text (tabular figures). That in-flow character is always the final value: it is
// what assistive technology reads (blank positions are visibility:hidden, so they are not read), and it is updated
// silently (no live region). While a position moves, its in-flow character is painted transparent and up to three
// aria-hidden glyph layers (.dg-g, absolutely placed on the same origin and baseline) draw the outgoing and incoming
// digits. When the position settles, its layers are removed and the plain character shows again: nothing at rest.
// The figure's own text alternative stays the section's job (the callers keep the figure aria-hidden and carry a .vh
// sentence, or an aria-label on a control); this file adds no ARIA except aria-hidden on its glyph layers.
//
// ---- Motion -----------------------------------------------------------------------------------------------------
// One spring per glyph, x in units of the travel D (.24em): 0 at rest, +-1 at the edge of the travel.
//   x'' = K (target - x) - C x'   (K 240, C 25: damping ratio .81, about 1.5 percent overshoot, settles in ~430 ms)
// integrated in fixed 1/240 s steps from the current position and velocity, so a value that lands mid-transition
// simply retargets every glyph: the arriving digit becomes a leaving one from where it is, and a leaving digit that
// is wanted again comes back. A glyph starts moving at PUSH (5 travels a second) when its delay ends: outgoing glyphs
// aim at 1.6 and vanish at 1 (about 110 ms); incoming ones start at 1 on the other side. Until its delay ends a glyph
// holds where it is.
// The cascade, and why it is in two halves: the changed positions' old digits leave right to left, STAGGER ms apart
// (at most 4 steps), and their new digits arrive in the same order and spacing, the first one only when the last old
// digit has started to leave. A leaving digit is unreadable sooner (about 50 ms) than an arriving one becomes readable
// (about 50 to 75 ms), so no frame shows a new digit that can be read beside an old digit that can still be read: the
// figure never reads as a number that was never set. The last position starts when it always did, so a roll takes
// as long as it did with one stagger. One change is every set() made in one task, across figures (a caller writing
// the parts of one line, or several figures for one state): the arrivals of all of them wait for the departures of
// all of them, and if any of them is part of a count (see Counts) all of them take the count's form.
// A change of length (some position goes blank or comes from blank, a leading digit) is set in two clean halves with
// a beat between them. It takes in the figures that read as one number with the one that changes length (figures side
// by side in one element, as a thousands figure and the rest); other figures of the same change keep the staggered
// crossover above, so a digit that stays never stands beside an empty position. In the number that changes length
// every old digit leaves at once, and the new digits arrive from BEAT (36) ms on,
// right to left STAGGER ms apart, a leading digit that comes from blank with the first of them. In a figure whose
// length changes, the positions that keep their digit play too (out and back in): a caller that closes up blank
// leading positions (by sliding the ink over them) moves the figure's digits by a cell, and a digit that is
// moved must not be seen moving. LAYOUT (64) ms after the change is the moment for that move: every old digit is down
// to opacity about .1 (legibility .02, deep in its grain) and no new one is over opacity .15 (legibility .05).
// What the eye sees is a function of |x|: opacity 1 - smoothstep(.04, .72, |x|) leaving and 1 - smoothstep(.3, 1,
// |x|) arriving (so the two barely overlap), blur up to min(.045em, 6px) times
// smoothstep(0, .8, |x|), and the grain: a mask of film grain that eats 0, 10, 24, 44 percent of the glyph in four
// steps of |x|, re-dealt every 42 ms (a 24 fps film flicker), its grain size following the type (1 to 1.5 px).
// Counts: a position that changes again less than FAST (140) ms after its previous change swaps crisply (its layers
// are dropped, the plain character shows), so no blur trails pile up. A call in which some position swaps crisply, or
// did within FAST, is part of a count: the positions that still play in full start at once (no stagger), their
// leaving glyph starts deep in its dissolve (COUNT_OUT .6: opacity about .07, the second grain level) and their
// arriving glyph mostly in (COUNT_IN .4: opacity about .95), and positions still moving from an earlier call are
// brought to that form, so no frame reads as an old leading digit beside new fast digits. With { last: true } the
// changing positions arrive a little softer (LAND_IN .55, opacity about .7), and a digit that already shows because it
// swapped crisply settles where it stands: sharp, pushed towards the arriving side, a small dip with a little blur and
// grain, and back (its previous digit is never shown again). A discrete change (nothing crisp) keeps the stagger.
// The grain masks are three fixed PNG tiles (assets/dg-grain-1.png to -3.png, rules in digits.css), drawn once from a
// seeded field, so the page needs no style element and no data: address at run time (the content policy).
// Reduced motion: every change is instant (no travel, no blur, no grain). Off screen or in a hidden tab: every
// transition finishes at once and changes are instant until the figure is back.
// Cost: one requestAnimationFrame loop for the page, only while some glyph moves; per moving glyph it writes a
// transform, an opacity and one custom property (the blur) and steps the mask's position at 24 Hz. No layout reads in
// the loop (font sizes are read once per figure on upgrade and on resize).
//
// ---- Debug (inert without the query) -------------------------------------------------------------------------------
// ?dg-speed=0.1   the clock runs at a tenth of real time
// ?dg-t=<ms>      the clock is frozen: after every change it jumps to <ms> after that change and stays there
// window.digitsDebug.step(ms) advances a frozen clock by ms and draws (exists only with one of those queries)

const D = 0.24;                 // em: the travel
const K = 240, C = 25;          // the spring
const EXIT = 1.6, PUSH = 5;     // where a leaving glyph aims; the starting speed of both glyphs (travels per s)
const STAGGER = 11, STAGGER_MAX = 4;   // ms between positions, in the departures and again in the arrivals
const BEAT = 36;                // ms: in a change of length, where the arrivals start (LAYOUT, 64 ms, is between)
const FAST = 140;               // ms: a position changing faster than this swaps crisply
const COUNT_OUT = 0.6, COUNT_IN = 0.4;   // in a count: where the leaving and the arriving glyph start (see move)
const LAND_IN = 0.55;           // the same for a count's { last } landing: a softer arrival (opacity about .7)
const SETTLE_KICK = 2.5;        // a { last } settle of a digit that already shows: its push, in PUSH (see settle)
const FLICKER = 42;             // ms: the grain is dealt again at 24 fps
const KEEP = [1, 0.9, 0.76, 0.56];   // share of the glyph the grain keeps, per level
const H = 1 / 240, MAX_DT = 1 / 20;
const TILE = 96;                // px: the grain tiles' size (assets/dg-grain-*.png)

const params = new URLSearchParams(location.search);
const speed = Math.max(0, +params.get("dg-speed") || 1);
const pin = params.get("dg-t");
const frozen = pin !== null && pin !== "" && isFinite(+pin);
const still = matchMedia("(prefers-reduced-motion: reduce)");

const smooth = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };

// ---- the clock: real time (scaled by dg-speed), or a frozen debug clock --------------------------------------------
let vt = 0;
const clock = () => (frozen ? vt : performance.now() * speed);

// ---- figures ---------------------------------------------------------------------------------------------------
const figs = new Set();
const active = new Set();       // figures with something moving (or waiting on a stagger)
let raf = 0, last = 0, acc = 0;
const isDigit = (c) => c >= "0" && c <= "9";

function format(fig, v) {
  let s = typeof v === "number" ? (isFinite(v) ? v.toFixed(fig.dec) : "") : String(v).trim();
  const dot = s.indexOf(".");
  let i = 0;
  while (i < s.length && isDigit(s[i])) i++;
  const intLen = dot >= 0 ? Math.min(dot, i) : i;
  return " ".repeat(Math.max(0, fig.int - intLen)) + s;   // a space is a blank digit position
}
const numeric = (s) => parseFloat(s.trim()) || 0;

function build(fig, str) {
  for (const p of fig.pos) clearGlyphs(p);
  fig.el.textContent = "";
  fig.pos = [];
  fig.layout = "";
  for (const c of str) {
    if (c === " " || isDigit(c)) {
      const span = document.createElement("span");
      span.className = "dg-p";
      const p = { el: span, ch: c === " " ? "" : c, prev: "", at: -1e9, crisp: -1e9, glyphs: [], text: span.appendChild(document.createTextNode(c === " " ? "0" : c)) };
      if (!p.ch) span.classList.add("dg-blank");
      fig.pos.push(p);
      fig.el.append(span);
      fig.layout += "d";
    } else {
      fig.el.append(c);
      fig.layout += c;
    }
  }
  fig.str = str;
}
const layoutOf = (str) => [...str].map((c) => (c === " " || isDigit(c) ? "d" : c)).join("");

// a position's in-flow character: always the final value; a blank is a hidden 0 (the width of a tabular figure)
function writeChar(p, ch) {
  p.ch = ch;
  const t = ch || "0";
  if (p.text.data !== t) p.text.data = t;
  p.el.classList.toggle("dg-blank", !ch);
}

function glyph(p, ch, x, v, target, start, role) {
  const el = document.createElement("span");
  el.className = "dg-g";
  el.setAttribute("aria-hidden", "true");
  el.textContent = ch;
  p.el.append(el);
  const g = { el, ch, x, v, target, next: target, start, role, k: -1, out: "", deal: 0, kick: 0 };
  p.glyphs.push(g);
  return g;
}
function clearGlyphs(p) {
  for (const g of p.glyphs) g.el.remove();
  p.glyphs.length = 0;
  p.el.classList.remove("dg-on");
}

function finish(fig) {
  for (const p of fig.pos) clearGlyphs(p);
  active.delete(fig);
}
const instantNow = (fig) => still.matches || document.hidden || !fig.seen;

function set(fig, value, opts = {}) {
  const str = format(fig, value);
  if (str === fig.str && !opts.last) {
    // nothing to change, but a figure still moving joins the change: if it is a count, it takes the count's form
    if (!opts.instant && active.has(fig)) (batch || openBatch(clock())).items.push({ fig, dir: 1, last: false, moves: [], settles: [] });
    return;
  }
  const now = clock();
  if (layoutOf(str) !== fig.layout) { drop(fig); build(fig, str); active.delete(fig); return; }
  const dir = opts.dir ? Math.sign(opts.dir) : numeric(str) >= numeric(fig.str) ? 1 : -1;
  const instant = opts.instant || instantNow(fig);
  const chars = [...str].filter((c) => c === " " || isDigit(c)).map((c) => (c === " " ? "" : c));
  fig.str = str;
  if (instant) {
    drop(fig);
    finish(fig);
    fig.pos.forEach((p, i) => { if (p.ch !== chars[i]) { p.prev = p.ch; p.at = now; } writeChar(p, chars[i]); });
    return;
  }
  // A call is part of a count when some position swaps crisply in it, or did within FAST. Then the positions that
  // play in full start at once (no stagger) and in count form (see move), so no frame shows an old leading digit
  // beside new fast digits. Otherwise (a discrete change) the two-half cascade (see Motion). The in-flow characters
  // and the crisp swaps are written now; the glyphs are placed once the whole change is known (see flush).
  const b = batch || openBatch(now);
  if (fig.pos.some((p, i) => now - p.crisp < FAST || (!opts.last && chars[i] !== p.ch && now - p.at < FAST))) b.counting = true;
  const item = { fig, dir, last: !!opts.last, moves: [], settles: [] };
  for (let i = fig.pos.length - 1; i >= 0; i--) {
    const p = fig.pos[i], ch = chars[i];
    if (ch !== p.ch) {
      const from = p.ch;
      const fast = now - p.at < FAST;
      p.prev = from; p.at = now;
      writeChar(p, ch);
      if (fast && !opts.last) { clearGlyphs(p); p.crisp = now; continue; }
      p.crisp = -1e9;
      item.moves.push({ p, from, to: ch });   // right to left: the index is the rank
    } else if (opts.last && now - p.crisp < FAST && p.ch) {
      p.crisp = -1e9;
      item.settles.push(p);
    }
  }
  b.items.push(item);
  active.add(fig);                              // not settled from this call on (the glyphs follow in flush)
}

// ---- one change: every set() of one task, placed together -------------------------------------------------------
let batch = null;
function openBatch(now) {
  batch = { now, counting: false, items: [] };
  queueMicrotask(flush);
  return batch;
}
// an instant set or a rebuild of a figure takes it out of the change being gathered
function drop(fig) { if (batch) batch.items = batch.items.filter((it) => it.fig !== fig); }

function flush() {
  const b = batch;
  batch = null;
  if (!b) return;
  const now = b.now, counting = b.counting;
  // a position written again later in the same task swapped crisply then: its entry is stale
  for (const it of b.items) {
    const seen = new Set();
    it.moves = it.moves.filter((m) => m.p.ch === m.to && !seen.has(m.p) && seen.add(m.p));
  }
  // figures side by side in one element read as one number (a thousands figure and the rest): that number changes
  // length when any of them does
  const grows = (it) => it.moves.some((m) => !m.from || !m.to);
  const lines = new Set();
  if (!counting) for (const it of b.items) if (grows(it)) lines.add(it.fig.el.parentElement);
  const length = (it) => lines.has(it.fig.el.parentElement);
  // the arrivals of the rest of the change start one rank after its last departure has started
  let lead = 0;
  for (const it of b.items) if (!length(it)) lead = Math.max(lead, Math.min(it.moves.length - 1, STAGGER_MAX));
  for (const it of b.items) {
    const moved = new Set();
    if (length(it)) {
      // the change of length: all old digits leave now; the new ones arrive from BEAT on, right to left, a leading
      // digit from blank with the first; in a figure whose length changes, a kept digit plays too
      const plays = grows(it);
      let r = 0;
      for (let i = it.fig.pos.length - 1; i >= 0; i--) {
        const p = it.fig.pos[i], m = it.moves.find((x) => x.p === p);
        if (!m && !(plays && p.ch)) continue;
        const k = m && !m.from ? 0 : Math.min(r++, STAGGER_MAX);
        if (m) move(p, m.from, m.to, it.dir, now, now + BEAT + k * STAGGER, false);
        else replay(p, it.dir, now, now + BEAT + k * STAGGER);
        moved.add(p);
      }
    } else it.moves.forEach((m, r) => {
      moved.add(m.p);
      const k = Math.min(r, STAGGER_MAX);
      if (counting) move(m.p, m.from, m.to, it.dir, now, now, it.last ? LAND_IN : COUNT_IN);
      else move(m.p, m.from, m.to, it.dir, now + k * STAGGER, now + (lead + k) * STAGGER, false);
    });
    // the digit already shows (it swapped crisply): it only settles in, from a little blur and grain; the digit
    // before it never comes back
    for (const p of it.settles) if (!moved.has(p)) { settle(p, it.dir, now); moved.add(p); }
    if (counting) for (const p of it.fig.pos) if (!moved.has(p) && p.glyphs.length) countForm(p, now);
  }
  const figsOf = new Set(b.items.map((it) => it.fig));
  for (const fig of figsOf) {
    if (fig.pos.some((p) => p.glyphs.length)) wake(fig);
    else active.delete(fig);
  }
  // a frozen debug clock jumps to dg-t after this change and stays there
  if (frozen && active.size) stepFrozen(+pin);
}

// One position goes from `from` to `to`. Every glyph it already shows is retargeted from where it is; a glyph that
// already shows `to` comes back instead of a new one arriving. Leaving glyphs start at `out`, the arriving one at `inn`
// (until then each holds where it is).
// In a count (count true) the leaving glyph starts already deep in its dissolve (at COUNT_OUT: opacity about .07,
// the second grain level) and the arriving one already mostly in (at COUNT_IN: opacity about .95, the first grain
// level, a little blur), so from the first painted frame the new digit is the one a reader sees.
// A digit that turns from arriving to leaving part way through its arrival (a change that lands on a roll still
// settling) keeps its look and leaves in step with the digits that were at rest: its leaving curve is read from the
// distance it has travelled since it turned (pc), starting from the point that shows what it showed. It neither
// dims at once (its position would stand empty before the new digit shows) nor lingers a beat behind the others (an
// old digit legible beside new ones, or one still legible when a change of length moves the figure).
function move(p, from, to, dir, out, inn, count) {   // count: false, or where the arriving glyph starts
  const s = dir > 0 ? -1 : 1;                   // screen direction a leaving digit takes: rising leaves upward
  if (!p.glyphs.length && from) glyph(p, from, count ? s * COUNT_OUT : 0, 0, 0, out, "out").kick = s * PUSH;
  let back = null;
  for (const g of p.glyphs) {
    g.wasIn = g.role === "in";
    if (!back && to && g.ch === to) {
      back = g; g.role = "in"; g.next = 0;
      if (count && Math.abs(g.x) > count) g.x = Math.sign(g.x) * count;
    } else {
      g.role = "out"; g.next = s * EXIT;
      if (count && g.x * s < COUNT_OUT) { g.x = s * COUNT_OUT; g.v = s * PUSH; }
      if (g.v * s < PUSH) g.kick = s * PUSH;
    }
    if (g === back || count) g.pc = null;
    else if (g.wasIn) g.pc = turnLevel(Math.abs(g.x)) - g.x * s;
    g.start = g === back ? inn : out;
  }
  if (to && !back) glyph(p, to, -s * (count || 1), 0, 0, inn, "in").kick = s * PUSH;
  while (p.glyphs.length > 3) {
    const i = p.glyphs.findIndex((g) => g.role === "out");
    p.glyphs.splice(i < 0 ? 0 : i, 1)[0].el.remove();
  }
  // drawn at once, so no frame ever shows a new layer before its first position is written
  for (const g of p.glyphs) draw(g, clock());
  p.el.classList.add("dg-on");
}

// A kept digit in a figure whose length changes: it leaves and comes back as itself, like a changed one, so the
// caller can move the figure while nothing of it can be read.
function replay(p, dir, out, inn) {
  const s = dir > 0 ? -1 : 1;
  clearGlyphs(p);
  p.prev = p.ch; p.at = out;
  const o = glyph(p, p.ch, 0, 0, 0, out, "out");
  o.kick = s * PUSH; o.next = s * EXIT;
  glyph(p, p.ch, -s, 0, 0, inn, "in").kick = s * PUSH;
  for (const g of p.glyphs) draw(g, clock());
  p.el.classList.add("dg-on");
}

// A position still moving from an earlier call when a count begins (a count's first step looks like a discrete
// change and starts a staggered move): it is brought into count form at once, so its old digit is not still waiting,
// sharp, beside the new fast digits.
function countForm(p, now) {
  for (const g of p.glyphs) {
    const s = Math.sign(g.role === "out" ? g.next : -g.x) || 1;
    if (g.role === "out") g.pc = null;
    if (g.role === "out" && Math.abs(g.x) < COUNT_OUT) { g.x = s * COUNT_OUT; g.v = s * PUSH; g.kick = 0; }
    if (g.role === "in" && Math.abs(g.x) > COUNT_IN) { g.x = -s * COUNT_IN; if (now < g.start) { g.v = s * PUSH; g.kick = 0; } }
    if (now < g.start) { g.start = now; g.target = g.next; }
    draw(g, now);
  }
}

// A { last } settle of a digit that already shows (it swapped crisply): the digit before it is never shown again. The
// digit itself, sharp and exactly where it rests, takes a push towards the arriving side (SETTLE_KICK times PUSH),
// dips by about .08em with a little blur and, at its deepest, the first grain level, and springs home: one soft
// arrival with no jump.
function settle(p, dir, now) {
  const s = dir > 0 ? -1 : 1;
  clearGlyphs(p);
  glyph(p, p.ch, 0, 0, 0, now, "in").kick = -s * PUSH * SETTLE_KICK;
  for (const g of p.glyphs) draw(g, now);
  p.el.classList.add("dg-on");
}

// ---- the frame loop ------------------------------------------------------------------------------------------------
// where on the leaving curve an arriving digit at |x| = a shows the same opacity
function turnLevel(a) {
  const o = 1 - smooth(0.3, 1, Math.min(1, a));
  let lo = 0, hi = 0.72;
  for (let i = 0; i < 14; i++) { const m = (lo + hi) / 2; if (1 - smooth(0.04, 0.72, m) > o) lo = m; else hi = m; }
  return lo;
}
function draw(g, now) {
  const out = g.role === "out";
  const a = Math.min(1, Math.max(0, out && g.pc != null ? g.x * Math.sign(g.next) + g.pc : Math.abs(g.x)));
  // a leaving digit is gone early in its travel; an arriving one shows late in its own, so the two barely overlap
  const o = out ? 1 - smooth(0.04, 0.72, a) : 1 - smooth(0.3, 1, a);
  const b = smooth(0, 0.8, a);
  const k = a < (out ? 0.12 : 0.34) ? 0 : a < (out ? 0.45 : 0.55) ? 1 : a < 0.75 ? 2 : 3;
  g.o = o; g.b = b;
  const key = `${(g.x * D).toFixed(4)}|${o.toFixed(3)}|${b.toFixed(3)}`;
  if (key !== g.out) {
    g.out = key;
    g.el.style.transform = `translate3d(0,${(g.x * D).toFixed(4)}em,0)`;
    g.el.style.opacity = o.toFixed(3);
    g.el.style.setProperty("--dg-b", b.toFixed(3));
  }
  if (k !== g.k) { g.k = k; if (k) g.el.dataset.k = k; else delete g.el.dataset.k; }
  if (k && now - g.deal >= FLICKER) {
    g.deal = now;
    g.el.style.setProperty("--dg-mx", `${(Math.random() * TILE) | 0}px`);
    g.el.style.setProperty("--dg-my", `${(Math.random() * TILE) | 0}px`);
  }
}

function advance(dt, now) {
  const steps = Math.floor((acc += dt) / H);
  acc -= steps * H;
  for (const fig of active) {
    let moving = false;
    for (const p of fig.pos) {
      if (!p.glyphs.length) continue;
      for (let i = p.glyphs.length - 1; i >= 0; i--) {
        const g = p.glyphs[i];
        if (now >= g.start) {
          g.target = g.next;
          if (g.kick) { g.v = g.kick; g.kick = 0; }   // the push is given when the glyph's own start comes
          for (let n = 0; n < steps; n++) { g.v += (K * (g.target - g.x) - C * g.v) * H; g.x += g.v * H; }
        }
        const gone = g.role === "out" && Math.abs(g.x) >= 1;
        if (gone) { g.el.remove(); p.glyphs.splice(i, 1); continue; }
        draw(g, now);
      }
      const settled = p.glyphs.every((g) => g.role === "in" && now >= g.start && Math.abs(g.x) < 0.004 && Math.abs(g.v) < 0.05);
      if (settled) clearGlyphs(p);
      else moving = true;
    }
    if (!moving) active.delete(fig);
  }
}

function frame(t) {
  const now = clock();
  advance(Math.min((t - last) / 1000, MAX_DT) * speed, now);
  last = t;
  raf = active.size && !frozen ? requestAnimationFrame(frame) : 0;
}

function wake(fig) {
  active.add(fig);
  if (frozen) return;                           // flush steps the frozen clock once per change
  if (!raf) { last = performance.now(); acc = 0; raf = requestAnimationFrame(frame); }
}

function stepFrozen(ms) {
  // advance a frozen clock in 1/60 s frames so the drawing is what a 60 Hz display shows at that moment
  let left = ms;
  while (left > 1e-6) {
    const d = Math.min(1000 / 60, left);
    vt += d; left -= d;
    advance(d / 1000, vt);
  }
  for (const fig of active) for (const p of fig.pos) for (const g of p.glyphs) draw(g, vt);
}

// ---- upgrade ------------------------------------------------------------------------------------------------------
const sizeOf = new ResizeObserver((list) => {
  for (const e of list) { const fig = e.target.__dg; if (fig) tile(fig); }
});
const io = new IntersectionObserver((list) => {
  for (const e of list) {
    const fig = e.target.__dg;
    if (!fig) continue;
    fig.seen = e.isIntersecting;
    if (!fig.seen) finish(fig);
  }
});
// grain size follows the type: 1 device-independent px per grain up to 64 px type, 2.25 px at 144 px and above
function tile(fig) {
  const fs = parseFloat(getComputedStyle(fig.el).fontSize) || 16;
  const g = Math.min(1.5, Math.max(1, fs / 96));
  fig.el.style.setProperty("--dg-tile", `${((TILE / Math.max(1, devicePixelRatio || 1)) * g).toFixed(2)}px`);
}

function upgrade(el) {
  if (el.__dg) return el.__dg;
  const text = el.textContent.trim();
  const m = /^(\d*)(?:\.(\d*))?/.exec(text) || ["", "", ""];
  const fig = {
    el, pos: [], str: "", layout: "", seen: false,
    int: Math.max(+el.dataset.digitsInt || 0, (m[1] || "").length || 1),
    dec: el.dataset.digitsDec != null && el.dataset.digitsDec !== "" ? +el.dataset.digitsDec : (m[2] || "").length,
  };
  el.__dg = fig;
  build(fig, format(fig, text));
  el.digitsSet = (v, o) => set(fig, v, o);
  Object.defineProperty(el, "digitsSettled", { configurable: true, get: () => !active.has(fig) });
  Object.defineProperty(el, "digitsValue", { configurable: true, get: () => fig.str.trim() });
  figs.add(fig);
  tile(fig);
  sizeOf.observe(el);
  io.observe(el);
  return fig;
}

document.querySelectorAll("[data-digits]").forEach(upgrade);

const finishAll = () => { for (const fig of figs) finish(fig); };
document.addEventListener("visibilitychange", () => { if (document.hidden) finishAll(); });
still.addEventListener("change", () => { if (still.matches) finishAll(); });

if (frozen || speed !== 1) {
  window.digitsDebug = {
    step(ms) { if (frozen) stepFrozen(ms); },
    upgrade,
    get time() { return clock(); },
    // what a reader sees: per position the most legible glyph (opacity x grain share x a blur penalty), or the
    // plain character at rest; "_" where nothing is legible (under .2)
    read(el) {
      const fig = el.__dg;
      let i = 0;
      return [...fig.layout].map((c) => (c !== "d" ? c : fig.pos[i++])).map((p) => {
        if (typeof p === "string") return p;
        if (!p.glyphs.length) return p.ch || " ";
        let best = null, bl = 0;
        for (const g of p.glyphs) {
          const l = (g.o ?? 1) * KEEP[Math.max(0, g.k)] * (1 - 0.5 * (g.b ?? 0));
          if (l > bl) { bl = l; best = g; }
        }
        return bl >= 0.2 ? best.ch : "_";
      }).join("");
    },
  };
}
