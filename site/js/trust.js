// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Trust: "A clean never signs you out" (css/trust.css).
//
// What it shows: a tray of what a browser keeps. A stack of copies of pages (the browser caches of the sample Mac,
// js/sample.js) in the page's orange, and three things in its blue that a clean never touches: passwords, sign-ins
// and cookies. Beside it a small browser window with a site where you are signed in.
//
// How it moves (only on the visitor's press; nothing plays by itself):
// - "Clear browser caches" takes the copies, top of the stack first: each lifts a little, turns and dissolves where
//   it lies, so no copy ever crosses a word. The figure's name says it was cleared. The three blue things stay where
//   they are and say "Kept". The window loads its page again, and its corner says you are still signed in.
// - "Browse again" lets the browser make new copies: the window loads its page and the copies settle back onto the
//   stack, each from just above its place.
// - The button always carries a label of one width: "Clearing" and "Browsing" while the play runs, then the next
//   action.
// - When the piece is first seen it arrives (tray, window, then the three things, 18 ms apart) and rests full.
// Reduced motion: the same rest; a press lands at once.
// Frames run only while a card moves; they write transforms and opacity.

import { PILE } from './sample.js';
import { Spring, ticker, still, inView } from './motion.js';

const root = document.getElementById('trust');
const demo = root && root.querySelector('.tr-promise');
if (demo) init();

function init() {
  const q = (s) => demo.querySelector(s);
  const BR = PILE.find((p) => p.id === 'browsers').gb;
  const btn = q('.tr-go'), btnT = q('.tr-go-t'), live = q('.tr-live');
  const fig = q('.tr-n'), capN = q('.tr-cap-n'), who = q('.tr-who-t'), win = q('.tr-win'), page = q('.tr-page'), tray = q('.tr-tray');
  if (!btn || !fig || !tray || !page) return;
  // the top of the stack is the last card in the markup
  const cards = [...demo.querySelectorAll('.tr-card')].map((el, i) => ({
    el, inner: el.firstElementChild, i, g: new Spring(0, 11, 1), mode: 'out', side: i % 2 ? 1 : -1,
  }));
  const fmt = BR.toFixed(1);
  fig.textContent = fmt;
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

  // ---- what the page says. The button's label changes at once, never through an empty pill.
  function swap(el, text, now) {
    if (!el || el.textContent === text) return;
    if (now || still.matches) { el.textContent = text; el.classList.remove('is-out'); return; }
    el.classList.add('is-out');
    setTimeout(() => { el.textContent = text; el.classList.remove('is-out'); }, 160);
  }
  const label = (text) => { btnT.textContent = text; };
  function reload() {
    if (still.matches) return;
    win.classList.remove('is-load');
    void win.offsetWidth;            // restart the page's load on a second press
    win.classList.add('is-load');
  }

  // ---- the two states
  function doClean() {
    loop.clear();
    clean = true;
    unit();
    demo.classList.add('is-clean');
    btn.classList.add('is-quiet');
    btn.setAttribute('aria-label', 'Browse again: the browser makes new copies of pages by itself');
    if (still.matches) {
      for (const c of cards) { c.mode = 'out'; c.g.jump(1); }
      draw();
      swap(capN, 'Cleared', true);
      who.textContent = 'Still signed in';
      label('Browse again');
    } else {
      label('Clearing');
      [...cards].reverse().forEach((c, k) => loop.later(k * 85, () => {
        if (c.mode === 'in') { c.mode = 'out'; c.g.jump(Math.min(c.g.x, 0.4)); }
        c.g.to = 1;
      }));
      loop.later(520, () => swap(capN, 'Cleared'));
      loop.later(560, reload);
      loop.later(1250, () => { who.textContent = 'Still signed in'; label('Browse again'); });
    }
    live.textContent = `Browser caches cleared, ${fmt} GB. Passwords, sign-ins and cookies were kept. You are still signed in.`;
  }

  function doBrowse() {
    loop.clear();
    clean = false;
    unit();
    demo.classList.remove('is-clean');
    btn.classList.remove('is-quiet');
    btn.removeAttribute('aria-label');
    who.textContent = 'Signed in';
    swap(capN, 'Copies of pages');
    if (still.matches) {
      for (const c of cards) { c.g.jump(0); }
      draw();
      label('Clear browser caches');
    } else {
      label('Browsing');
      reload();
      cards.forEach((c, k) => {
        c.mode = 'in'; c.g.jump(1);
        loop.later(420 + k * 18, () => { c.g.to = 0; });
      });
      draw();
      loop.later(1150, () => label('Clear browser caches'));
    }
    live.textContent = `The browser made new copies of the pages it opened, ${fmt} GB.`;
  }

  btn.addEventListener('click', () => { if (clean) doBrowse(); else doClean(); });

  // ---- first sight: the arrival, then rest until a press
  if (still.matches) demo.classList.add('is-seen');
  inView(demo, (on) => { if (on) demo.classList.add('is-seen'); }, 0.55);
  addEventListener('resize', () => { unit(); draw(); });

}

// "What leaves your Mac" (css/trust.css, "what leaves your Mac"). When first seen, your Mac and the two places
// arrive and the one question travels out on its lane, once. A new version waits on GitHub; it comes in
// only on the visitor's press of Install, which is the point: nothing here happens by itself. A second press puts
// the picture back. The motion is css transitions on transforms and opacity; reduced motion lands at once.
const ask = root && root.querySelector('.tr-ask');
if (ask) initAsk();

function initAsk() {
  const q = (s) => ask.querySelector(s);
  const btn = q('.ta-go'), btnT = q('.tr-go-t'), live = q('.ta-live'), pkN = q('.ta-pk-n');
  if (!btn) return;
  root.classList.add('tr-js');
  let done = false;
  const swap = (el, text) => {
    if (!el || el.textContent === text) return;
    if (still.matches) { el.textContent = text; return; }
    el.classList.add('is-out');
    setTimeout(() => { el.textContent = text; el.classList.remove('is-out'); }, 160);
  };
  btn.addEventListener('click', () => {
    done = !done;
    ask.classList.toggle('is-installed', done);
    btn.classList.toggle('is-quiet', done);
    btnT.textContent = done ? 'Show again' : 'Show an update';
    if (pkN) setTimeout(() => swap(pkN, done ? 'Installed' : 'New version'), done && !still.matches ? 1000 : 0);
    live.textContent = done ? 'You pressed Install. Only now does the new version download from GitHub.'
      : 'The new version waits again until you press Install.';
  });
  if (still.matches) ask.classList.add('is-seen');
  inView(ask, (on) => { if (on) ask.classList.add('is-seen'); }, 0.45);
}
