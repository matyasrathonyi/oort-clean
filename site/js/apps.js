// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Uninstall apps and their leftovers: a waterline that plays one act by itself (css/apps.css). The markup holds the
// words, the list for a page without scripts and the six app columns (buttons with data-id). This script builds the
// drawn parts of each column from js/sample.js (APPS), puts the line where the words on the left end, places the
// water under it and plays the act when the piece comes into view:
//   arrival     the six apps stand on the line with their parts under it (done by about 0.9 s);
//   the Trash   a Trash appears over one app, the icon goes into it, its part stays under the line in grey and the
//               one figure rolls from 0.0 to that part's size, "left behind";
//   oort clean  the grey part goes up into the line and the figure rolls back to 0.0;
//   a rest, the app comes back with its part, a rest, and the same act with the next app: a slow loop.
// The first round's Trash, with the part that stayed and its figure, stands from about 1.4 s after scroll-in, and
// oort clean begins at 2.5 s, so the whole act is told inside the first three seconds. Later rounds take their time.
// The visitor's hand mirrors the act: pointing at an app names it with its two sizes; pressing an app drags it to the
// Trash (its part stays, the figure adds it); pressing a part that stayed lets oort clean take it. After a press the
// piece is the visitor's until nobody has touched it for IDLE ms (never while the pointer or the keyboard's focus is
// on it); then everything comes back and the act plays on. The act also waits while the pointer or focus is on the
// piece. Reduced motion: the still state with the first app in the Trash, its part left and the figure showing it;
// nothing plays by itself; a press lands at once. Every figure comes from sample.js.

import { APPS } from './sample.js';
import { Spring, ticker, inView, still, setDigits, icon, held } from './motion.js';

const root = document.getElementById('apps');
if (root && root.querySelector('.wl-field')) init(root);

function init(root) {
  // ---- the act's timing, ms
  const FIRST = 350;                          // from scroll-in: the first round starts as the apps land
  const BIN = 0, UP = 240, LEFT = 700, BIN_OFF = 1500;
  // oort clean comes CLEAN ms into a round; the first round is quicker, so the answer begins inside three seconds
  // from scroll-in (350 + 2150 ms). After it: the app comes back, a rest, the next round.
  const CLEAN_1 = 2150, CLEAN = 3000, BACK = 2600, ROUND = 5400;
  const IDLE = 14000;                         // after a visitor's press

  const r1 = (x) => Math.round(x * 10) / 10;
  const g1 = (v) => `${r1(v).toFixed(1)} GB`;
  const below = (a) => r1(a.support + a.caches);
  const MAX = Math.max(...APPS.map(below));

  const $ = (s) => root.querySelector(s);
  const piece = $('.wl-piece'), up = $('.wl-up'), field = $('.wl-field'), band = $('.wl-apps'), sea = $('.wl-sea');
  const totalEl = $('.wl-total'), what = $('.wl-what'), line = $('.wl-line');
  const wide = matchMedia('(min-width: 1200px)'), phone = matchMedia('(max-width: 699.98px)');

  const el = (tag, cls, kids = []) => { const e = document.createElement(tag); if (cls) e.className = cls; e.append(...kids); return e; };
  const block = (cls, gbv, from) => {
    const b = el('span', `wl-b ${cls}`);
    b.style.setProperty('--gb', gbv);
    b.style.setProperty('--d0', (from / MAX).toFixed(3));
    b.style.setProperty('--d1', ((from + gbv) / MAX).toFixed(3));
    return b;
  };

  // ---- the columns
  const cols = [];
  root.querySelectorAll('.wl-app').forEach((b, i) => {
    const a = APPS.find((x) => x.id === b.dataset.id);
    if (!a) return;
    b.classList.add(`wl-c-${a.id}`);
    const ic = el('span', 'wl-ic sh-box');
    ic.append(icon(a.icon), el('span', 'wl-wet'));
    const buoy = el('span', 'wl-buoy', [ic]);
    const drop = el('span', 'wl-drop', [block('wl-sup', a.support, 0), block('wl-cac', a.caches, a.support)]);
    const bin = el('span', 'wl-bin', [icon('trash')]);
    b.prepend(el('span', 'wl-ring'));
    b.append(el('span', 'wl-ghost', [icon('app-missing')]), bin, buoy, el('span', 'wl-hang', [drop]));
    cols.push({ a, b, buoy, bin, drop, wet: ic.querySelector('.wl-wet'), ring: b.querySelector('.wl-ring'),
      state: 'here',                        // here | trash (its part stayed) | gone (oort clean took the part)
      arr: new Spring(0, 15, 0.72),          // landing on the line
      h: new Spring(0, 11, 0.95),            // the part below: 1 down, 0 drawn up into the line
      up: new Spring(0, 6, 1),               // the icon going into the Trash
      bn: new Spring(0, 9, 0.8),             // the Trash over it
      hov: new Spring(0, 30, 0.8),           // pointing
      ph: i * 1.7 + 0.4, per: 4.4 + ((i * 0.83) % 1.9) });
  });
  root.style.setProperty('--deep', MAX);

  // ---- the figure: what the apps in the Trash left behind
  const leftNow = () => r1(cols.filter((c) => c.state === 'trash').reduce((s, c) => s + below(c.a), 0));
  function figure(o) { setDigits(totalEl, leftNow(), o); }

  // ---- the line under the figure: what just happened, or the app pointed at
  let quietT = 0;
  function say(s) {
    clearTimeout(quietT);
    if (!s) { what.classList.add('is-quiet'); quietT = setTimeout(() => { what.textContent = ''; }, 360); return; }
    what.textContent = s; what.classList.remove('is-quiet');
  }
  const named = (c) => `${c.a.name}: ${g1(c.a.app)} in Finder, ${g1(below(c.a))} elsewhere.`;
  const pickOnly = (c) => cols.forEach((x) => x.b.classList.toggle('is-pick', x === c));
  function label(c) {
    if (c.state === 'here') return `${named(c)} Press to drag it to the Trash.`;
    if (c.state === 'trash') return `${c.a.name} is in the Trash. ${g1(below(c.a))} stayed. Press to let oort clean take it.`;
    return `${c.a.name}: oort clean took the rest.`;
  }

  // ---- the steps, shared by the act and the visitor's hand
  function toTrash(c) {
    if (c.state !== 'here') return;
    c.state = 'trash';
    pickOnly(c);
    // the app's name steps away first, then the Trash stands where it was; afterwards the Trash goes first
    if (!still.matches) c.b.classList.add('is-fly');
    T.later(still.matches ? 0 : 160, () => { if (c.state === 'trash') { c.bn.to = 1; T.wake(); } });
    T.later(still.matches ? 0 : UP, () => { c.up.to = 1; T.wake(); });
    // the figure and the line change together, when the icon is in the Trash and the part has stayed
    T.later(still.matches ? 0 : LEFT, () => {
      if (c.state !== 'trash') return;
      c.b.classList.add('is-left');
      figure(still.matches ? { instant: true } : undefined);
      say(`${c.a.name} went to the Trash.`);
    });
    T.later(still.matches ? 0 : BIN_OFF, () => { c.bn.to = 0; T.wake(); });
    T.later(still.matches ? 0 : BIN_OFF + 320, () => c.b.classList.remove('is-fly'));
    c.b.setAttribute('aria-label', label(c));
    T.wake();
  }
  function take(c) {
    if (c.state !== 'trash') return;
    c.state = 'gone';
    c.b.classList.remove('is-left', 'is-fly');
    c.b.classList.add('is-gone');
    c.bn.to = 0; c.up.jump(Math.max(c.up.x, c.up.to)); c.up.to = 1;
    c.h.to = 0;
    figure();
    say('oort clean took the rest.');
    c.b.setAttribute('aria-label', label(c));
    T.wake();
  }
  // the app comes back with its part
  function back(c) {
    c.state = 'here';
    c.b.classList.remove('is-left', 'is-gone', 'is-fly', 'is-pick');
    // an app that was away lands on the line again as at the start, with its name, while its part comes down
    if (c.up.x > 0.05 || c.up.to > 0) { c.up.jump(0); c.arr.jump(still.matches ? 1 : 0); c.arr.to = 1; }
    c.up.to = 0; c.bn.to = 0; c.h.to = 1;
    c.b.setAttribute('aria-label', label(c));
  }
  function backAll() { cols.forEach(back); figure(); say(''); T.wake(); }

  // ---- motion
  let inside = false, hover = false, mine = false, played = false, tNow = 0, run = 0, idleRun = 0, lastTouch = 0;
  let icPx = 72, liftPx = 40;
  const amp = new Spring(0, 3, 1);           // the bob fades in and out instead of stopping dead
  const springs = (c) => [c.arr, c.h, c.up, c.bn, c.hov];
  const bobbing = () => inside && !still.matches && !held(root) && !document.hidden;
  const T = ticker((ms) => {
    tNow = ms;
    amp.to = bobbing() ? 1 : 0;
    let busy = !amp.step();
    for (const c of cols) for (const s of springs(c)) if (!s.step()) busy = true;
    return busy || bobbing();
  }, draw);
  function draw() {
    const t = tNow / 1000;
    const A = (phone.matches ? 1.1 : 1.8) * amp.x;
    for (const c of cols) {
      c.drop.style.transform = `translate3d(0,${((c.h.x - 1) * 100).toFixed(2)}%,0)`;
      const b = A * Math.sin((2 * Math.PI * t) / c.per + c.ph);
      const arr = c.arr.x, u = Math.max(0, c.up.x);
      // into the Trash: the icon rises by its own size and --lift and grows small, and fades as it goes in
      const y = b * (1 - u) - (1 - arr) * 26 - c.hov.x * 4 * (1 - u) - u * (icPx + liftPx);
      const sc = 1 - u * 0.62;
      c.buoy.style.transform = `translate3d(0,${y.toFixed(2)}px,0) scale(${sc.toFixed(3)})`;
      c.buoy.style.opacity = (Math.min(1, arr * 1.6) * (1 - Math.max(0, Math.min(1, (u - 0.7) / 0.3)))).toFixed(3);
      c.wet.style.transform = `translate3d(0,${(-y / sc).toFixed(2)}px,0)`;
      c.wet.style.opacity = (1 - Math.min(1, u * 3)).toFixed(3);
      const bn = Math.max(0, c.bn.x);
      c.bin.style.opacity = Math.min(1, bn).toFixed(3);
      c.bin.style.transform = `translate3d(-50%,${((1 - bn) * 10 + (u > 0.85 && c.bn.to ? 2 : 0)).toFixed(2)}px,0)`;
      const land = Math.max(0, Math.min(1, arr)) * (1 - u);
      c.ring.style.opacity = (land * (0.55 + 0.45 * (c.b.classList.contains('is-pick') ? 1 : 0) + 0.25 * c.hov.x)).toFixed(3);
      c.ring.style.transform = `scale(${(1 + b * 0.02 + (1 - Math.min(1, arr)) * 0.4).toFixed(3)},1)`;
    }
  }
  function jumpAll() {
    for (const c of cols) for (const s of springs(c)) s.jump(s === c.hov ? 0 : s.to);
    draw();
  }

  // the arrival: icons land, the parts come down together
  function arrive() {
    cols.forEach((c, i) => T.later(i * 18, () => { c.arr.to = 1; }));
    cols.forEach((c, i) => T.later(140 + i * 40, () => { c.h.to = 1; }));
  }
  // the still state: the first app in the Trash, its part left, the figure showing it
  function tell() {
    run++; idleRun++;
    T.clear();
    cols.forEach((c) => { back(c); c.arr.to = 1; });
    const c = cols[0];
    c.state = 'trash'; c.up.to = 1; c.bn.to = 0;
    c.b.classList.add('is-left'); pickOnly(c);
    c.b.setAttribute('aria-label', label(c));
    figure({ instant: true });
    what.textContent = `${c.a.name} went to the Trash.`; what.classList.remove('is-quiet');
    jumpAll();
  }

  // the act: each step waits while the piece is not free (out of view, pointed at, focused, a hidden tab)
  const free = () => inside && !hover && !held(root) && !document.hidden && !still.matches && !mine;
  function at(ms, fn) {
    const r = run;
    const go = () => { if (r !== run) return; if (free()) fn(); else T.later(600, go); };
    T.later(ms, go);
  }
  function round(i, t0) {
    const c = cols[i % cols.length];
    const clean = t0 + (i === 0 && t0 ? CLEAN_1 : CLEAN);
    at(t0 + BIN, () => toTrash(c));
    at(clean, () => take(c));
    at(clean + BACK, () => { back(c); say(''); T.wake(); });
    at(clean + ROUND, () => round(i + 1, 0));
  }
  function film() {
    run++;
    arrive();
    round(0, FIRST);
  }
  // after a visitor's press: everything comes back once the piece has been left alone, then the act plays on
  function wait() {
    const r = ++idleRun;
    const check = () => {
      if (r !== idleRun) return;
      if (inside && !hover && !held(root) && !document.hidden && !still.matches && performance.now() - lastTouch >= IDLE) {
        mine = false; run++; T.clear(); backAll(); T.later(1400, () => { run++; round(0, 600); });
      } else T.later(1000, check);
    };
    T.later(1000, check);
  }

  // ---- the visitor's hand
  function touch() {
    lastTouch = performance.now();
    if (!mine && !still.matches) {
      mine = true; run++;
      // what the act was doing stands as it is; an app that was mid-act finishes its step
      wait();
    }
  }
  cols.forEach((c) => {
    c.b.addEventListener('click', () => {
      touch();
      if (c.state === 'here') toTrash(c);
      else if (c.state === 'trash') take(c);
      else { back(c); say(''); }
      line.textContent = what.textContent || label(c);
      if (still.matches) jumpAll();
    });
    c.b.addEventListener('pointerenter', (e) => {
      if (e.pointerType !== 'mouse') return;
      c.hov.to = 1;
      if (c.state === 'here') { pickOnly(c); say(named(c)); }
      T.wake();
    });
    c.b.addEventListener('pointerleave', () => { c.hov.to = 0; T.wake(); });
    c.b.addEventListener('focus', () => {
      cols.forEach((x) => { x.b.tabIndex = x === c ? 0 : -1; });
      if (c.state === 'here') { pickOnly(c); say(named(c)); }
    });
  });
  band.addEventListener('keydown', (e) => {
    const i = cols.findIndex((c) => c.b === document.activeElement), n = cols.length;
    if (i < 0) return;
    const to = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key];
    if (to === undefined) return;
    e.preventDefault();
    cols[(to + n) % n].b.focus();
  });
  field.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') hover = true; });
  field.addEventListener('pointerleave', () => { hover = false; if (mine) lastTouch = Math.max(lastTouch, performance.now() - IDLE + 4000); T.wake(); });
  root.addEventListener('focusin', () => { if (mine) lastTouch = performance.now(); });

  // ---- layout: the line, the water
  function layout() {
    const cs = getComputedStyle(root);
    const ft = parseFloat(cs.getPropertyValue('--ftop')) || 150;
    const la = wide.matches ? Math.max(ft, up.offsetHeight) : ft;
    root.style.setProperty('--la', `${la}px`);
    icPx = parseFloat(cs.getPropertyValue('--ic')) || 72;
    liftPx = parseFloat(cs.getPropertyValue('--lift')) || 40;
    const P = piece.getBoundingClientRect(), A = band.getBoundingClientRect();
    const top = A.top - P.top + la;
    sea.style.top = `${top}px`;
    sea.style.height = `${Math.max(0, P.height - top)}px`;
  }

  // ---- start
  root.classList.add('wl-js');
  cols.forEach((c, i) => { c.b.tabIndex = i === 0 ? 0 : -1; c.b.setAttribute('aria-label', label(c)); });
  figure({ instant: true });
  layout();
  new ResizeObserver(layout).observe(piece);
  new ResizeObserver(layout).observe(up);
  if (still.matches) tell();
  draw();
  inView(band, (on) => {
    inside = on;
    if (on && !played) { played = true; if (still.matches) tell(); else film(); }
    T.wake();
  }, 0.4);
  still.addEventListener('change', () => { if (still.matches) { mine = false; tell(); } T.wake(); });
  root.addEventListener('focusout', () => T.wake());
  document.addEventListener('visibilitychange', () => { if (!document.hidden) T.wake(); });
}
