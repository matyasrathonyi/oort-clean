// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Apps at their true size: a waterline (css/apps.css). The markup holds the words, the list for a page without
// scripts, the six app columns (buttons with data-id) and the three removed apps' columns. This script builds the
// drawn parts inside each column from js/sample.js, puts the line where the words on the left end (so what Finder
// shows sits on the line and the true size hangs under it), places the water, tells the reveal once when the piece
// comes into view (the icons land, then app after app the part below the line comes down while its figure and the
// true size roll from what Finder shows), lets the icons bob a little while in view, and plays the two ways of
// removing the picked app: dragged to the Trash (the icon goes, what hangs below stays) or removed with oort clean
// (all of it goes). A leftover of a removed app is ticked and goes when pressed. Every figure comes from sample.js.

import { APPS, REMOVED } from './sample.js';
import { Spring, ticker, inView, still, setDigits, icon, held } from './motion.js';

const root = document.getElementById('apps');
if (root && root.querySelector('.wl-field')) init(root);

function init(root) {
  const r1 = (x) => Math.round(x * 10) / 10;
  const g1 = (v) => `${r1(v).toFixed(1)} GB`;
  const below = (a) => r1(a.support + a.caches);
  const truth = (a) => r1(a.app + a.support + a.caches);
  const MAXA = Math.max(...APPS.map(below)), MAXR = Math.max(...REMOVED.map((r) => r.left));
  const MAX = Math.max(MAXA, MAXR);
  const sumOf = (list, f) => r1(list.reduce((s, x) => s + f(x), 0));
  const WORD = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine'];
  const word = (n) => WORD[n] || String(n);

  const $ = (s) => root.querySelector(s);
  const piece = $('.wl-piece'), up = $('.wl-up'), bandA = $('.wl-apps'), bandR = $('.wl-gone');
  const seaA = $('.wl-sea:not(.wl-sea-r)'), seaR = $('.wl-sea-r');
  const finderEl = $('.wl-finder'), totalEl = $('.wl-total'), cap = $('.wl-real-cap'), sumSay = $('.wl-sum-say');
  const leftT = $('.wl-left-t'), leftN = $('.wl-ln'), leftBox = $('.wl-left-n');
  const pickNm = $('.wl-pick-nm'), pickA = $('.wl-pick-a');
  const parts = $('.wl-parts'), partS = $('.wl-part-s'), partC = $('.wl-part-c');
  const line = $('.wl-line');
  const btn = { trash: $('[data-wl="trash"]'), remove: $('[data-wl="remove"]'), again: $('[data-wl="again"]') };
  const wide = matchMedia('(min-width: 1200px)'), phone = matchMedia('(max-width: 699.98px)');

  const el = (tag, cls, kids = []) => { const e = document.createElement(tag); if (cls) e.className = cls; e.append(...kids); return e; };
  const block = (cls, gbv, from, name) => {
    const b = el('span', `wl-b ${cls}`, [el('span', 'wl-bl', [...(name ? [document.createTextNode(name)] : []), el('b', '', [g1(gbv)])])]);
    b.style.setProperty('--gb', gbv);
    b.style.setProperty('--d0', (from / MAX).toFixed(3));
    b.style.setProperty('--d1', ((from + gbv) / MAX).toFixed(3));
    b.gbv = gbv;
    return b;
  };
  const tick = () => { const t = el('span', 'wl-tick'); t.append(icon('check')); return t; };

  // ---- the columns
  const cols = [];
  root.querySelectorAll('.wl-app').forEach((b) => {
    const a = APPS.find((x) => x.id === b.dataset.id);
    if (!a) return;
    b.classList.add(`wl-c-${a.id}`);
    const ic = el('span', 'wl-ic sh-box');
    ic.append(icon(a.icon), el('span', 'wl-wet'));
    const buoy = el('span', 'wl-buoy', [ic]);
    const drop = el('span', 'wl-drop', [block('wl-sup', a.support, 0, 'App data'), block('wl-cac', a.caches, a.support, 'Caches')]);
    const plus = el('span', 'wl-plus');
    b.prepend(el('span', 'wl-ring'));
    b.append(el('span', 'wl-ghost', [icon('app-missing')]), buoy, el('span', 'wl-hang', [drop]), plus);
    cols.push({ kind: 'app', a, b, buoy, wet: ic.querySelector('.wl-wet'), ring: b.querySelector('.wl-ring'), drop, plus,
      n: b.querySelector('.wl-n'), state: 'here', way: '' });
  });
  const apps = cols.slice();
  root.querySelectorAll('.wl-rem').forEach((b) => {
    const r = REMOVED.find((x) => x.id === b.dataset.id);
    if (!r) return;
    const drop = el('span', 'wl-drop', [block('wl-old', r.left, 0, '')]);
    drop.append(tick());
    const plus = el('span', 'wl-plus');
    b.append(el('span', 'wl-ghost', [icon('app-missing')]), el('span', 'wl-hang', [drop]), plus);
    cols.push({ kind: 'rem', r, b, drop, plus, state: 'here' });
  });
  const rems = cols.filter((c) => c.kind === 'rem');
  root.style.setProperty('--deep-a', MAX);
  root.style.setProperty('--deep-r', MAXR);

  cols.forEach((c, i) => {
    c.arr = new Spring(0, 15, 0.72);         // landing on the line
    c.h = new Spring(0, 8.5, 0.9);           // the part below: 1 down, 0 drawn up into the line
    c.up = new Spring(0, 7, 1);              // the icon going away
    c.hov = new Spring(0, 30, 0.8);          // hover
    c.ph = i * 1.7 + 0.4; c.per = 4.4 + ((i * 0.83) % 1.9);
  });

  // ---- the figures
  const live = () => apps.filter((c) => c.state === 'here');
  const lefts = () => [...apps.filter((c) => c.state === 'trash').map((c) => below(c.a)), ...rems.filter((c) => c.state === 'here').map((c) => c.r.left)];
  const finderNow = () => sumOf(live(), (c) => c.a.app);
  const trueNow = () => sumOf(live(), (c) => truth(c.a));
  function counts(o) {
    const n = live().length;
    cap.textContent = n === 0 ? 'None of the six apps is left.'
      : `${word(n)} ${n === 1 ? 'app' : 'apps'}, with what ${n === 1 ? 'it keeps' : 'they keep'} elsewhere.`;
    sumSay.textContent = n === 0 ? 'None of the six apps is left.'
      : `${word(n)} of this Mac's apps take ${g1(finderNow())} as Finder shows them, and ${g1(trueNow())} with what they keep elsewhere.`;
    const L = lefts(), k = L.length;
    leftT.textContent = k ? `Left behind by ${k} removed app${k === 1 ? '' : 's'}` : 'Nothing left behind';
    leftBox.hidden = !k;
    if (k) setDigits(leftN, r1(L.reduce((x, y) => x + y, 0)), o);
  }

  // ---- picking
  let pick = apps.find((c) => c.b.getAttribute('aria-checked') === 'true') || apps[0];
  function label(c) {
    const a = c.a;
    if (c.state === 'here') return `${a.name}: ${g1(a.app)} in Finder, ${g1(truth(a))} at its true size`;
    if (c.state === 'trash') return `${a.name}: in the Trash, ${g1(below(a))} left behind`;
    return `${a.name}: removed`;
  }
  function readout() {
    const c = pick, a = c.a;
    pickNm.textContent = a.name;
    parts.className = `wl-parts wl-c-${a.id}`;
    if (c.state === 'here') pickA.textContent = `${g1(a.app)} in Finder, ${g1(truth(a))} in all.`;
    else if (c.state === 'trash') pickA.textContent = `In the Trash. ${g1(below(a))} stays on the Mac.`;
    else pickA.textContent = c.way === 'clean' ? `Removed, with the ${g1(below(a))} it kept.` : 'Removed, with what it left.';
    partS.textContent = g1(a.support); partC.textContent = g1(a.caches);
    parts.toggleAttribute('data-none', c.state === 'gone' || c.state === 'cleared');
    const off = (b, v) => b.setAttribute('aria-disabled', v ? 'true' : 'false');
    off(btn.trash, c.state !== 'here');
    off(btn.remove, c.state !== 'here' && c.state !== 'trash');
  }
  function choose(c, focus) {
    pick = c;
    apps.forEach((x) => { const on = x === c; x.b.setAttribute('aria-checked', on ? 'true' : 'false'); x.b.tabIndex = on ? 0 : -1; });
    if (focus) c.b.focus();
    readout();
    T.wake();
  }
  apps.forEach((c) => {
    c.b.setAttribute('aria-label', label(c));
    c.b.addEventListener('click', () => choose(c));
    c.b.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { c.hov.to = 1; T.wake(); } });
    c.b.addEventListener('pointerleave', () => { c.hov.to = 0; T.wake(); });
  });
  bandA.addEventListener('keydown', (e) => {
    const i = apps.indexOf(pick), n = apps.length;
    const to = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key];
    if (to === undefined) return;
    e.preventDefault();
    choose(apps[(to + n) % n], true);
  });

  // ---- what a press does
  const say = (s) => { line.textContent = s; };
  const done = () => { btn.again.hidden = false; };
  function rise(c, v) {
    c.plus.textContent = `+${g1(v)}`;
    c.plus.classList.remove('is-up'); void c.plus.offsetWidth; c.plus.classList.add('is-up');
  }
  function figures() { setDigits(finderEl, finderNow()); setDigits(totalEl, trueNow()); }
  function after(c) {
    counts();
    if (c.kind === 'app') c.b.setAttribute('aria-label', label(c));
    readout(); done();
    if (still.matches) jumpAll();
    T.wake();
  }
  function trash() {
    const c = pick;
    if (c.state !== 'here') return;
    c.state = 'trash'; c.way = 'trash';
    c.up.to = 1;
    c.b.classList.add('is-left');
    setDigits(c.n, below(c.a));
    figures();
    say(`${c.a.name} is in the Trash. The ${g1(below(c.a))} it keeps elsewhere is still on the Mac.`);
    after(c);
  }
  function remove() {
    const c = pick;
    if (c.state === 'here') {
      c.state = 'gone'; c.way = 'clean';
      c.up.to = 1; c.h.to = 0;
      c.b.classList.add('is-gone');
      figures();
      rise(c, truth(c.a));
      say(`${c.a.name} is gone, and so is the ${g1(below(c.a))} it kept elsewhere. ${g1(truth(c.a))} in all.`);
    } else if (c.state === 'trash') {
      c.state = 'cleared';
      c.h.to = 0;
      c.b.classList.add('is-gone');
      rise(c, below(c.a));
      say(`What ${c.a.name} left behind is gone. ${g1(below(c.a))}.`);
    } else return;
    after(c);
  }
  function leftover(c) {
    if (c.state !== 'here' || c.b.classList.contains('is-ticked')) return;
    c.b.classList.add('is-ticked');
    const go = () => {
      c.state = 'gone';
      c.h.to = 0;
      c.b.classList.add('is-gone');
      c.b.setAttribute('aria-disabled', 'true');
      c.b.setAttribute('aria-label', `${c.r.name}: what it left is gone`);
      rise(c, c.r.left);
      counts();
      if (still.matches) jumpAll();
      T.wake();
    };
    say(`What ${c.r.name} left behind is gone. ${g1(c.r.left)}.`);
    done();
    if (still.matches) go(); else T.later(420, go);
  }
  function again() {
    T.clear();
    cols.forEach((c) => {
      c.state = 'here';
      c.up.to = 0; c.h.to = 1;
      c.b.classList.remove('is-left', 'is-gone', 'is-ticked');
      c.plus.classList.remove('is-up');
      if (c.kind === 'rem') { c.b.removeAttribute('aria-disabled'); c.b.setAttribute('aria-label', `Remove what ${c.r.name} left: ${g1(c.r.left)}`); }
      else { setDigits(c.n, truth(c.a)); c.b.setAttribute('aria-label', label(c)); }
    });
    figures();
    counts();
    readout();
    btn.again.hidden = true;
    say('Back to the start.');
    if (still.matches) jumpAll();
    T.wake();
    btn.remove.focus();
  }
  btn.trash.addEventListener('click', () => { if (btn.trash.getAttribute('aria-disabled') !== 'true') trash(); });
  btn.remove.addEventListener('click', () => { if (btn.remove.getAttribute('aria-disabled') !== 'true') remove(); });
  btn.again.addEventListener('click', again);
  rems.forEach((c) => {
    c.b.setAttribute('aria-label', `Remove what ${c.r.name} left: ${g1(c.r.left)}`);
    c.b.addEventListener('click', () => leftover(c));
  });

  // ---- motion
  let inside = false, played = false, tNow = 0;
  const amp = new Spring(0, 3, 1);           // the bob fades in and out instead of stopping dead
  const springs = (c) => [c.arr, c.h, c.up, c.hov];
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
      if (c.kind !== 'app') continue;
      const picked = c === pick ? 1 : 0;
      const b = A * Math.sin((2 * Math.PI * t) / c.per + c.ph);
      const arr = c.arr.x, up = c.up.x;
      // dragged to the Trash, the icon lifts away up and to the side; removed with oort clean, it draws down into
      // the line together with what hangs below, and both are gone
      const tr = c.way === 'trash', cl = c.way === 'clean';
      const y = b * (1 - up) - (1 - arr) * 26 - c.hov.x * 4 * (1 - up) - (tr ? up * 84 : 0);
      const x = tr ? up * 38 : 0, rot = tr ? up * 11 : 0, sc = cl ? 1 - up * 0.82 : 1;
      c.buoy.style.transform = `translate3d(${x.toFixed(2)}px,${y.toFixed(2)}px,0) rotate(${rot.toFixed(2)}deg) scale(${sc.toFixed(3)})`;
      c.buoy.style.opacity = (Math.min(1, arr * 1.6) * (tr ? 1 - Math.max(0, (up - 0.3) / 0.55) : 1 - Math.max(0, (up - 0.45) / 0.5))).toFixed(3);
      c.wet.style.transform = `translate3d(0,${(-y / sc).toFixed(2)}px,0) rotate(${(-rot).toFixed(2)}deg)`;
      const land = Math.max(0, Math.min(1, arr)) * (1 - up);
      c.ring.style.opacity = (land * (0.55 + 0.45 * picked + 0.25 * c.hov.x)).toFixed(3);
      c.ring.style.transform = `scale(${(1 + b * 0.02 + (1 - Math.min(1, arr)) * 0.4).toFixed(3)},1)`;
    }
  }
  function jumpAll() {
    for (const c of cols) { c.arr.jump(1); c.h.jump(c.h.to); c.up.jump(c.up.to); c.hov.jump(0); }
    draw();
  }
  // the told state, at once: everything in place, the figures true
  function tell() {
    played = true;
    T.clear();
    root.classList.add('is-in', 'is-true', 'is-left-in');
    cols.forEach((c) => { c.arr.to = 1; if (c.state !== 'gone' && c.state !== 'cleared') c.h.to = 1; });
    apps.forEach((c) => { if (c.state === 'here') setDigits(c.n, truth(c.a), { instant: true }); });
    setDigits(finderEl, finderNow(), { instant: true });
    setDigits(totalEl, trueNow(), { instant: true });
    counts({ instant: true });
    jumpAll();
  }
  function reveal() {
    played = true;
    if (still.matches || held(root)) { tell(); return; }
    root.classList.add('is-in');
    apps.forEach((c, i) => T.later(i * 18, () => { c.arr.to = 1; }));
    const t0 = 700, dt = 300;
    let run = finderNow();
    apps.forEach((c, i) => T.later(t0 + i * dt, () => {
      if (held(root)) { tell(); return; }
      if (c.state !== 'here') return;
      c.h.to = 1;
      setDigits(c.n, truth(c.a));
      run += below(c.a);
      setDigits(totalEl, r1(run));
    }));
    const t1 = t0 + apps.length * dt;
    T.later(t1 + 60, () => root.classList.add('is-true'));
    rems.forEach((c, i) => T.later(t1 + 360 + i * 140, () => { if (c.state === 'here') c.h.to = 1; }));
    T.later(t1 + 700, () => root.classList.add('is-left-in'));
  }

  // ---- layout: the line, the water, the words in the blocks
  function layout() {
    const cs = getComputedStyle(root);
    const ft = parseFloat(cs.getPropertyValue('--ftop')) || 150, fr = parseFloat(cs.getPropertyValue('--ftop-r')) || ft;
    const la = wide.matches ? Math.max(ft, up.offsetHeight) : ft;
    const lr = wide.matches ? la : fr;
    root.style.setProperty('--la', `${la}px`);
    root.style.setProperty('--lr', `${lr}px`);
    const P = piece.getBoundingClientRect(), A = bandA.getBoundingClientRect(), R = bandR.getBoundingClientRect();
    const topA = A.top - P.top + la;
    const endA = wide.matches ? P.height + 120 : (phone.matches ? A.bottom - P.top + 24 : Math.max(A.bottom, R.bottom) - P.top + 48);
    // (the water ends inside the section: nothing of this piece reaches into the next one)
    const floor = root.getBoundingClientRect().bottom - P.top;
    seaA.style.top = `${topA}px`; seaA.style.height = `${Math.max(0, Math.min(endA, floor) - topA)}px`;
    if (phone.matches) {
      const topR = R.top - P.top + lr;
      seaR.style.top = `${topR}px`; seaR.style.height = `${Math.max(0, R.bottom - P.top + 24 - topR)}px`;
    }
    const u = parseFloat(cs.getPropertyValue('--u')) || 30;
    root.querySelectorAll('.wl-b').forEach((b) => {
      const h = b.gbv * u;
      b.classList.toggle('is-room', h >= 40);
      b.classList.toggle('is-thin', h >= 18 && h < 40);
    });
  }

  // ---- start
  root.classList.add('wl-js');
  setDigits(finderEl, finderNow(), { instant: true });
  setDigits(totalEl, finderNow(), { instant: true });
  apps.forEach((c) => setDigits(c.n, c.a.app, { instant: true }));
  counts({ instant: true });
  choose(pick);
  layout();
  new ResizeObserver(layout).observe(piece);
  new ResizeObserver(layout).observe(up);
  draw();
  inView(bandA, (on) => {
    inside = on;
    if (on && !played) reveal();
    T.wake();
  }, 0.4);
  still.addEventListener('change', () => { if (still.matches && played) tell(); T.wake(); });
  root.addEventListener('focusout', () => T.wake());
  document.addEventListener('visibilitychange', () => { if (!document.hidden) T.wake(); });
}
