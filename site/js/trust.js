// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Trust: the four marks (at the end of the imports' block, `marks`) and "A clean never signs you out"
// (css/trust.css), a film that plays by itself.
//
// What it shows: a tray of what a browser keeps. A stack of copies of pages (the browser caches of the sample Mac,
// js/sample.js) in the page's orange, and three things in its blue that a clean never touches: passwords, sign-ins
// and cookies. Beside it a small browser window with a site where you are signed in.
//
// The film, from the moment the picture is in view:
//   0 to 1.0 s   it stands full (and arrives: tray, window, then the three things, 18 ms apart)
//   1.0 s        a clean passes: the copies lift a little and dissolve where they lie, top of the stack first, so
//                none crosses a word; "Cleared"; the three say "Kept"; the page loads again and says "Still signed
//                in". All of it is told before 3 s.
//   then         it rests cleaned, the browser makes new copies (the page loads, the copies settle back onto the
//                stack), it rests full, and the clean passes again: a slow loop.
// The visitor's hand, optional: pointing at the picture holds the film where it is (what already moves finishes);
// a press on the stack clears it now, or brings the copies back when it is empty. The film then goes on from there.
// It pauses off screen, in a hidden tab and while the keyboard's focus is inside.
// Reduced motion: the cleared end state, still; a press on the stack lands at once.
// Frames run only while a card moves; they write transforms and opacity. The waits between scenes are timers.

import { PILE } from './sample.js';
import { Spring, ticker, still, held, inView } from './motion.js';

const FIRST = 1000;          // ms the full picture stands before the first clean
const CLEANED = 6500;        // ms from a clean's start to the next browsing
const FULL = 4400;           // ms from browsing's start to the next clean

const root = document.getElementById('trust');
const demo = root && root.querySelector('.tr-promise');
if (demo) init();
const row = root && root.querySelector('.tr-plain');
if (row) marks(row);

// The four marks under the heading. Each arrives by itself when the row comes into view, one after another, on a
// soft spring that runs its --p from 0 to 1 (css/trust.css turns it into the mark's own move), and again when the
// row comes back into view. Then, while the row is in view, the marks take turns: every BEAT ms the next one gets a
// small push and plays its move again. The visitor's hand, optional: pointing at a mark leans it a little further,
// a press gives it a push. Reduced motion: the marks stand.
function marks(row) {
  const all = [...row.querySelectorAll('.tr-p')].map((li) => ({ li, mk: li.querySelector('.tr-mk'), s: new Spring(1, 7, 0.34), out: '' }));
  if (all.some((m) => !m.mk)) return;
  const tk = ticker(() => { let busy = false; for (const m of all) if (!m.s.step()) busy = true; return busy; }, () => {
    for (const m of all) { const o = m.s.x.toFixed(3); if (o !== m.out) { m.out = o; m.mk.style.setProperty('--p', o); } }
  });
  const away = () => { tk.clear(); all.forEach((m) => m.s.jump(0)); tk.wake(); };
  const stand = () => { tk.clear(); all.forEach((m) => m.s.jump(1)); tk.wake(); };
  const BEAT = 2200;
  let here = false, turn = 0, beatT = 0;
  const beat = () => {
    beatT = setTimeout(beat, BEAT);
    if (!here || still.matches || document.hidden) return;
    const m = all[turn++ % all.length];
    if (m.s.to === 1) { m.s.v += 5; tk.wake(); }
  };
  if (!still.matches) away();
  inView(row, (on) => {
    here = on;
    clearTimeout(beatT);
    row.classList.toggle('is-here', on && !still.matches);
    if (still.matches) return;
    if (on) { all.forEach((m, i) => tk.later(i * 220, () => { m.s.to = 1; })); turn = 0; beatT = setTimeout(beat, BEAT + 900); } else away();
  }, 0.3);
  for (const m of all) {
    m.li.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && here && !still.matches && m.s.to >= 1) { m.s.to = 1.3; tk.wake(); } });
    m.li.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse' && m.s.to > 1) { m.s.to = 1; tk.wake(); } });
    m.li.addEventListener('click', () => { if (here && !still.matches && m.s.to >= 1) { m.s.v += 5; tk.wake(); } });
  }
  still.addEventListener('change', () => { row.classList.toggle('is-here', here && !still.matches); if (still.matches || here) stand(); else away(); });
}

function init() {
  const q = (s) => demo.querySelector(s);
  const BR = PILE.find((p) => p.id === 'browsers').gb;
  const fig = q('.tr-n'), capN = q('.tr-cap-n'), who = q('.tr-who-t'), win = q('.tr-win'), tray = q('.tr-tray');
  const stage = q('.tr-stage'), stack = q('.tr-copies');
  if (!fig || !tray || !stage || !stack) return;
  // the top of the stack is the last card in the markup
  const cards = [...demo.querySelectorAll('.tr-card')].map((el, i) => ({
    el, inner: el.firstElementChild, i, g: new Spring(0, 11, 1), mode: 'out', side: i % 2 ? 1 : -1,
  }));
  fig.textContent = BR.toFixed(1);
  root.classList.add('tr-js');

  let clean = false, U = 1;
  const unit = () => { U = tray.clientWidth / 560 || 1; };

  const loop = ticker(() => {
    let moving = false;
    for (const c of cards) if (!c.g.step()) moving = true;
    return moving;
  }, draw);

  function draw() {
    for (const c of cards) {
      const e = c.g.x, s = c.inner.style;
      if (e < 1e-3) { s.transform = ''; s.opacity = ''; continue; }
      if (c.mode === 'out') {
        // lifts a little off the stack, turns away from the middle and dissolves where it lies
        const k = e * e * (3 - 2 * e), f = Math.min(1, Math.max(0, (e - 0.12) / 0.75));
        s.transform = `translate(${(c.side * 18 * k * U).toFixed(2)}px,${(-22 * k * U).toFixed(2)}px) rotate(${(c.side * 9 * k).toFixed(2)}deg) scale(${(1 + 0.05 * Math.sin(Math.PI * Math.min(1, e * 1.8)) - 0.3 * k).toFixed(4)})`;
        s.opacity = (1 - f * f * (3 - 2 * f)).toFixed(3);
      } else {
        // settles back onto the stack from just above its place
        s.transform = `translate(0px,${(-10 * e * U).toFixed(2)}px) scale(${(1 - 0.06 * e).toFixed(4)})`;
        s.opacity = (1 - e).toFixed(3);
      }
    }
  }

  function swap(el, text, now) {
    if (!el || el.textContent === text) return;
    if (now || still.matches) { el.textContent = text; el.classList.remove('is-out'); return; }
    el.classList.add('is-out');
    setTimeout(() => { el.textContent = text; el.classList.remove('is-out'); }, 160);
  }
  function reload() {
    if (still.matches) return;
    win.classList.remove('is-load');
    void win.offsetWidth;            // restart the page's load
    win.classList.add('is-load');
  }

  // ---- the two scenes
  function doClean() {
    loop.clear();
    clean = true;
    unit();
    demo.classList.add('is-clean');
    if (still.matches) {
      for (const c of cards) { c.mode = 'out'; c.g.jump(1); }
      draw();
      swap(capN, 'Cleared', true);
      who.textContent = 'Still signed in';
      return;
    }
    [...cards].reverse().forEach((c, k) => loop.later(k * 85, () => {
      if (c.mode === 'in') { c.mode = 'out'; c.g.jump(Math.min(c.g.x, 0.4)); }
      c.g.to = 1;
    }));
    loop.later(520, () => swap(capN, 'Cleared'));
    loop.later(560, reload);
    loop.later(1250, () => { who.textContent = 'Still signed in'; });
    plan(CLEANED, doBrowse);
  }

  function doBrowse() {
    loop.clear();
    clean = false;
    unit();
    demo.classList.remove('is-clean');
    who.textContent = 'Signed in';
    swap(capN, 'Copies of pages');
    if (still.matches) {
      for (const c of cards) c.g.jump(0);
      draw();
      return;
    }
    reload();
    cards.forEach((c, k) => {
      c.mode = 'in'; c.g.jump(1);
      loop.later(420 + k * 60, () => { c.g.to = 0; });
    });
    draw();
    plan(FULL, doClean);
  }

  // ---- the schedule: one timer for the next scene, held while the film may not go on
  let timer = 0, due = 0, left = 0, next = null, seen = false, inSight = false, pointing = false;
  const blocked = () => !inSight || pointing || document.hidden || held(demo);
  function plan(ms, fn) { clearTimeout(timer); timer = 0; next = fn; left = ms; arm(); }
  function arm() {
    if (!next || timer || blocked()) return;
    due = performance.now() + left;
    timer = setTimeout(() => { timer = 0; const f = next; next = null; f(); }, left);
  }
  function hold() { if (timer) { clearTimeout(timer); timer = 0; left = Math.max(0, due - performance.now()); } }
  const settle = () => (blocked() ? hold() : arm());

  // ---- the visitor's hand, optional
  stage.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { pointing = true; settle(); } });
  stage.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') { pointing = false; settle(); } });
  stack.addEventListener('click', () => { if (clean) doBrowse(); else doClean(); });
  document.addEventListener('visibilitychange', settle);

  // ---- first sight
  if (still.matches) { demo.classList.add('is-seen'); doClean(); }
  inView(stage, (on) => {
    inSight = on;
    if (on && !seen) { seen = true; demo.classList.add('is-seen'); if (!still.matches) plan(FIRST, doClean); }
    settle();
  }, 0.6);
  addEventListener('resize', () => { unit(); draw(); });
}
