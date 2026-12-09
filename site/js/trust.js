// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Trust: "A clean never signs you out" (css/trust.css).
//
// What it shows: a tray of what a browser keeps. A stack of copies of pages (the browser caches of the sample Mac,
// js/sample.js) in the page's orange, and three things in its blue that a clean never touches: passwords, sign-ins
// and cookies. Beside it a small browser window with a site where you are signed in.
//
// How it moves:
// - A clean takes the copies, top of the stack first: each lifts and dissolves upward. The figure's name says it was cleared.
//   The three blue things stay where they are and say "Kept". The window loads its page again, and its corner says
//   you are still signed in.
// - "Browse a while" lets the browser make new copies: the window loads its page and the copies fly from it into
//   the tray on an arc.
// - When the piece is first seen it arrives (tray, window, then the three things, 18 ms apart) and, unless the
//   visitor has pressed or the keyboard's focus is inside, it runs one clean by itself and stays in that state.
// Reduced motion: the piece stands cleaned (its told state) from the start; a press lands at once.
// Frames run only while a card moves; they write transforms and opacity.

import { PILE } from './sample.js';
import { Spring, ticker, still, held, inView } from './motion.js';

const root = document.getElementById('trust');
const demo = root && root.querySelector('.tr-promise');
if (demo) init();

function init() {
  const q = (s) => root.querySelector(s);
  const BR = PILE.find((p) => p.id === 'browsers').gb;
  const btn = q('.tr-go'), btnT = q('.tr-go-t'), noteT = q('.tr-note-t'), live = q('.tr-live');
  const fig = q('.tr-n'), capN = q('.tr-cap-n'), who = q('.tr-who-t'), win = q('.tr-win'), page = q('.tr-page'), tray = q('.tr-tray');
  if (!btn || !fig || !tray || !page) return;
  // the top of the stack is the last card in the markup
  const cards = [...demo.querySelectorAll('.tr-card')].map((el, i) => ({
    el, inner: el.firstElementChild, i, g: new Spring(0, 11, 1), mode: 'out', fx: 0, fy: 0, side: i % 2 ? 1 : -1,
  }));
  const fmt = BR.toFixed(1);
  fig.textContent = fmt;
  root.classList.add('tr-js');

  let clean = false, touched = false, seen = false, auto = 0, U = 1;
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
        // lifts off the stack, turns a little away from the middle, rises out of the tray and fades on the way
        const k = e * e * (3 - 2 * e), f = Math.min(1, Math.max(0, (e - 0.3) / 0.7));
        s.transform = `translate(${(c.side * 34 * k * U).toFixed(2)}px,${(-190 * k * U).toFixed(2)}px) rotate(${(c.side * 14 * k).toFixed(2)}deg) scale(${(1 + 0.08 * Math.sin(Math.PI * Math.min(1, e * 1.6)) - 0.22 * k).toFixed(4)})`;
        s.opacity = (1 - f * f * (3 - 2 * f)).toFixed(3);
      } else {
        // comes from the window's page on an arc and lands in its place
        const x = c.fx * e, y = c.fy * e - Math.sin(Math.PI * e) * 80 * U;
        s.transform = `translate(${x.toFixed(2)}px,${y.toFixed(2)}px) scale(${(1 - 0.72 * e).toFixed(4)})`;
        s.opacity = Math.min(1, (1 - e) * 3.5).toFixed(3);
      }
    }
  }

  // ---- what the page says
  function swap(el, text, now) {
    if (!el || el.textContent === text) return;
    if (now || still.matches) { el.textContent = text; el.classList.remove('is-out'); return; }
    el.classList.add('is-out');
    setTimeout(() => { el.textContent = text; el.classList.remove('is-out'); }, 160);
  }
  function reload() {
    if (still.matches) return;
    win.classList.remove('is-load');
    void win.offsetWidth;            // restart the page's load on a second press
    win.classList.add('is-load');
  }

  // ---- the two states
  function doClean(byVisitor, now) {
    loop.clear();
    clean = true;
    unit();
    demo.classList.add('is-clean');
    btn.classList.add('is-quiet');
    swap(btnT, 'Browse a while', now);
    swap(noteT, `${fmt} GB freed. Passwords, sign-ins and cookies stayed.`, now);
    if (now || still.matches) {
      for (const c of cards) { c.mode = 'out'; c.g.jump(1); }
      draw();
      swap(capN, 'Cleared', true);
      who.textContent = 'Still signed in';
    } else {
      [...cards].reverse().forEach((c, k) => loop.later(k * 85, () => {
        if (c.mode === 'in') { c.mode = 'out'; c.g.jump(Math.min(c.g.x, 0.4)); }
        c.g.to = 1;
      }));
      loop.later(520, () => swap(capN, 'Cleared'));
      loop.later(560, reload);
      loop.later(1250, () => { who.textContent = 'Still signed in'; });
    }
    btn.setAttribute('aria-label', 'Browse a while: the browser makes new copies of pages');
    if (byVisitor) live.textContent = `Browser caches cleared, ${fmt} GB. Passwords, sign-ins and cookies were kept. You are still signed in.`;
  }

  function doBrowse(byVisitor) {
    loop.clear();
    clean = false;
    unit();
    demo.classList.remove('is-clean');
    btn.classList.remove('is-quiet');
    swap(btnT, 'Clear browser caches');
    swap(noteT, 'The browser makes new copies as you browse.');
    who.textContent = 'Signed in';
    swap(capN, 'Copies of pages');
    btn.removeAttribute('aria-label');
    if (still.matches) {
      for (const c of cards) { c.g.jump(0); }
      draw();
    } else {
      // each copy starts at the middle of the window's page, small, and flies into its place
      const p = page.getBoundingClientRect();
      const px = p.left + p.width / 2, py = p.top + p.height * 0.35;
      reload();
      cards.forEach((c, k) => {
        const r = c.el.getBoundingClientRect();
        c.fx = px - (r.left + r.width / 2); c.fy = py - (r.top + r.height / 2);
        c.mode = 'in'; c.g.jump(1);
        loop.later(380 + k * 18, () => { c.g.to = 0; });
      });
      draw();
    }
    if (byVisitor) live.textContent = `The browser made new copies of the pages it opened, ${fmt} GB.`;
  }

  btn.addEventListener('click', () => {
    touched = true;
    clearTimeout(auto);
    if (clean) doBrowse(true); else doClean(true);
  });

  // ---- first sight: the arrival, then one clean by itself
  if (still.matches) { demo.classList.add('is-seen'); doClean(false, true); }
  inView(demo, (on) => {
    if (!on) { clearTimeout(auto); return; }
    if (!seen) { seen = true; demo.classList.add('is-seen'); }
    if (!touched && !clean && !still.matches) {
      clearTimeout(auto);
      auto = setTimeout(() => {
        if (touched || clean || held(demo) || document.hidden) return;
        doClean(false);
      }, 1900);
    }
  }, 0.55);
  addEventListener('resize', () => { unit(); draw(); });

  const pic = root.querySelector('.tr-pic');
  if (pic) inView(pic, (on) => { if (on) pic.classList.add('is-seen'); }, 0.8);
}
