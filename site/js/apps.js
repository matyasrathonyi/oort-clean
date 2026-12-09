// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Uninstall apps and their leftovers: a waterline that plays by itself (css/apps.css). The markup holds the words,
// the list for a page without scripts, the six app columns (buttons with data-id) and the three removed apps'
// columns. This script builds the drawn parts inside each column from js/sample.js, puts the line where the words on
// the left end (what Finder shows sits on the line, what the apps take in all hangs under it), places the water and
// plays a quiet film when the piece comes into view:
//   the intro   the six apps stand on the line as Finder shows them, then app after app what each keeps elsewhere
//               comes down and the figure rolls from 20.6 GB in Finder to 61.0 GB in all (done by about 1 s, and
//               it stands a second so it can be read);
//   oort clean  one app is removed: the icon and everything below it go into the line together, the figure falls
//               by the whole. This is the heading's point, so it is told inside the first three seconds;
//   the Trash   another app is dragged to the Trash: a Trash appears above it, the icon goes into it, what hung
//               below stays and joins what removed apps left behind;
//   leftovers   what the removed apps left is cleared;
//   a rest, then everything stands again and the film plays from the start.
// The visitor's hand is a layer on top: pointing at an app names it in the pick line; pressing an app removes it with
// everything it kept; pressing a leftover clears it. After a press the piece is the visitor's: the film waits until
// nobody has touched it for IDLE ms (and never while the pointer or the keyboard's focus is on it), then puts
// everything back and plays on. The film also waits while the pointer or the focus is on the piece. Reduced motion:
// the still end of the intro; nothing plays by itself; a press lands at once. Every figure comes from sample.js.

import { APPS, REMOVED } from './sample.js';
import { Spring, ticker, inView, still, setDigits, icon, held } from './motion.js';

const root = document.getElementById('apps');
if (root && root.querySelector('.wl-field')) init(root);

function init(root) {
  // ---- the film's timing, ms
  const DROP0 = 240, DROP = 120;              // the intro: first part comes down, then one app after another
  const PICK2_AT = 1900, CLEAN_AT = 2150;     // from scroll-in: the true size stands a second, then one app is named and removed by oort clean
  const TRASH_AT = 6400;                      // the Trash step
  const LEFT_AT = 11000;                      // what removed apps left is cleared
  const RESET_AT = 15800, AGAIN = 1000;       // everything stands again; the intro follows
  const IDLE = 14000;                         // after a visitor's press

  const r1 = (x) => Math.round(x * 10) / 10;
  const g1 = (v) => `${r1(v).toFixed(1)} GB`;
  const below = (a) => r1(a.support + a.caches);
  const truth = (a) => r1(a.app + a.support + a.caches);
  const MAXR = Math.max(...REMOVED.map((r) => r.left));
  const MAX = Math.max(...APPS.map(below), MAXR);
  const sumOf = (list, f) => r1(list.reduce((s, x) => s + f(x), 0));
  const WORD = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine'];
  const word = (n) => WORD[n] || String(n);

  const $ = (s) => root.querySelector(s);
  const piece = $('.wl-piece'), up = $('.wl-up'), field = $('.wl-field'), bandA = $('.wl-apps'), bandR = $('.wl-gone');
  const seaA = $('.wl-sea:not(.wl-sea-r)'), seaR = $('.wl-sea-r');
  const finderEl = $('.wl-finder'), totalEl = $('.wl-total'), cap = $('.wl-real-cap'), sumSay = $('.wl-sum-say');
  const leftT = $('.wl-left-t'), leftN = $('.wl-ln'), leftBox = $('.wl-left-n');
  const pickNm = $('.wl-pick-nm'), pickA = $('.wl-pick-a');
  const parts = $('.wl-parts'), partS = $('.wl-part-s'), partC = $('.wl-part-c');
  const line = $('.wl-line');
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
    drop.append(tick());
    const bin = el('span', 'wl-bin', [icon('trash')]);
    const plus = el('span', 'wl-plus');
    b.prepend(el('span', 'wl-ring'));
    b.append(el('span', 'wl-ghost', [icon('app-missing')]), bin, buoy, el('span', 'wl-hang', [drop]), plus);
    cols.push({ kind: 'app', a, b, buoy, bin, wet: ic.querySelector('.wl-wet'), ring: b.querySelector('.wl-ring'), drop, plus,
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
  const byId = (id) => apps.find((c) => c.a.id === id);
  // the film's two apps: the one with the most kept elsewhere is removed by oort clean, the first of the others goes
  // to the Trash
  const CLEAN = apps.reduce((m, c) => (below(c.a) > below(m.a) ? c : m), apps[0]);
  const TRASH = byId('ve') && byId('ve') !== CLEAN ? byId('ve') : apps.find((c) => c !== CLEAN);
  root.style.setProperty('--deep-a', MAX);
  root.style.setProperty('--deep-r', MAXR);

  cols.forEach((c, i) => {
    c.arr = new Spring(0, 15, 0.72);         // landing on the line
    c.h = new Spring(0, 8.5, 0.9);           // the part below: 1 down, 0 drawn up into the line
    c.up = new Spring(0, 5.5, 1);            // the icon going away
    c.hov = new Spring(0, 30, 0.8);          // pointing
    c.bn = new Spring(0, 9, 0.8);            // the Trash above it: 0 away, 1 there
    c.ph = i * 1.7 + 0.4; c.per = 4.4 + ((i * 0.83) % 1.9);
  });

  // ---- the figures
  const live = () => apps.filter((c) => c.state === 'here');
  const leftCols = () => [...apps.filter((c) => c.state === 'trash'), ...rems.filter((c) => c.state === 'here')];
  const leftOf = (c) => (c.kind === 'app' ? below(c.a) : c.r.left);
  const finderNow = () => sumOf(live(), (c) => c.a.app);
  // an app in the Trash is gone from Finder, but what it left is still on the Mac: it stays in the total until cleared
  const binned = () => apps.filter((c) => c.state === 'trash');
  const trueNow = () => r1(sumOf(live(), (c) => truth(c.a)) + sumOf(binned(), (c) => below(c.a)));
  function counts(o) {
    const n = live().length, t = binned().length;
    cap.textContent = n === 0 && !t ? 'None of the six apps is left.'
      : t ? `${word(n)} ${n === 1 ? 'app' : 'apps'}, and what ${t === 1 ? 'one' : word(t).toLowerCase()} in the Trash left.`
        : `${word(n)} ${n === 1 ? 'app' : 'apps'}, with what ${n === 1 ? 'it keeps' : 'they keep'} elsewhere.`;
    sumSay.textContent = n === 0 ? 'None of the six apps is left.'
      : `${word(n)} of this Mac's apps take ${g1(finderNow())} as Finder shows them, and ${g1(trueNow())} with what they keep elsewhere.`;
    const L = leftCols(), k = L.length;
    leftT.textContent = k ? `Left behind by ${k} removed app${k === 1 ? '' : 's'}` : 'Nothing left behind';
    leftBox.hidden = !k;
    if (k) setDigits(leftN, sumOf(L, leftOf), o);
  }
  const figures = (o) => { setDigits(finderEl, finderNow(), o); setDigits(totalEl, trueNow(), o); };

  // ---- the pick line: the app named, its state in a few words
  let pick = TRASH;
  function label(c) {
    const a = c.a;
    if (c.state === 'here') return `${a.name}: ${g1(a.app)} in Finder, ${g1(truth(a))} in all. Press to remove it with everything it kept.`;
    if (c.state === 'trash') return `${a.name}: in the Trash, ${g1(below(a))} stays on the Mac. Press to clear it.`;
    return `${a.name}: removed`;
  }
  function show(c) {
    pick = c;
    apps.forEach((x) => x.b.classList.toggle('is-pick', x === c));
    const a = c.a;
    pickNm.textContent = a.name;
    parts.className = `wl-parts wl-c-${a.id}`;
    if (c.state === 'here') pickA.textContent = `${g1(a.app)} in Finder, ${g1(truth(a))} in all.`;
    else if (c.state === 'trash') pickA.textContent = `Dragged to the Trash. ${g1(below(a))} stays on the Mac.`;
    else if (c.way === 'clean') pickA.textContent = `oort clean removed it, with the ${g1(below(a))} it kept.`;
    else pickA.textContent = `What it left is cleared. ${g1(below(a))}.`;
    partS.textContent = g1(a.support); partC.textContent = g1(a.caches);
    parts.toggleAttribute('data-none', c.state === 'gone' || c.state === 'cleared');
    T.wake();
  }
  function showLeft(v) {
    apps.forEach((x) => x.b.classList.remove('is-pick'));
    pickNm.textContent = 'Leftovers';
    pickA.textContent = `Cleared. ${g1(v)}.`;
    parts.toggleAttribute('data-none', true);
  }

  // ---- the steps, shared by the film and the visitor's hand
  function rise(c, v) {
    c.plus.textContent = `+${g1(v)}`;
    c.plus.classList.remove('is-up'); void c.plus.offsetWidth; c.plus.classList.add('is-up');
  }
  const settle = (c) => { if (c.kind === 'app') c.b.setAttribute('aria-label', label(c)); else c.b.setAttribute('aria-label', `${c.r.name}: what it left is cleared`); };
  function toTrash(c) {
    if (c.state !== 'here') return;
    c.state = 'trash'; c.way = 'trash';
    c.bn.to = 1;
    if (!still.matches) c.b.classList.add('is-fly');
    T.later(still.matches ? 0 : 380, () => { c.up.to = 1; T.wake(); });
    T.later(still.matches ? 0 : 1500, () => { c.bn.to = 0; c.b.classList.add('is-left'); T.wake(); });
    T.later(still.matches ? 0 : 1900, () => c.b.classList.remove('is-fly'));
    if (still.matches) c.b.classList.add('is-left');
    setDigits(c.n, below(c.a));
    figures(); counts(); settle(c); show(c);
  }
  function clean(c) {
    if (c.state === 'here') {
      c.state = 'gone'; c.way = 'clean';
      c.up.to = 1; c.h.to = 0;
      c.b.classList.add('is-gone');
      rise(c, truth(c.a));
      figures();
    } else if (c.state === 'trash') {
      c.state = 'cleared';
      c.h.to = 0;
      c.b.classList.add('is-gone');
      rise(c, below(c.a));
    } else return;
    counts(); settle(c); show(c);
  }
  function clearLeft(c) {
    if (c.state !== 'here' || c.b.classList.contains('is-ticked')) return;
    c.b.classList.add('is-ticked');
    const go = () => {
      c.state = 'gone';
      c.h.to = 0;
      c.b.classList.add('is-gone');
      rise(c, c.r.left);
      counts(); settle(c);
      if (still.matches) jumpAll();
      T.wake();
    };
    if (still.matches) go(); else T.later(420, go);
  }
  function clearAll() {
    const L = leftCols();
    if (!L.length) return;
    const v = sumOf(L, leftOf);
    L.forEach((c, i) => T.later(i * 160, () => {
      if (c.kind === 'app') { c.b.classList.add('is-ticked'); T.later(420, () => clean(c)); } else clearLeft(c);
    }));
    T.later(420 + L.length * 160, () => showLeft(v));
  }
  // everything stands again: the parts go up into the line, the icons come back
  function reset() {
    cols.forEach((c) => {
      c.state = 'here';
      c.up.to = 0; c.h.to = 0; c.bn.to = 0;
      c.b.classList.remove('is-left', 'is-gone', 'is-ticked', 'is-fly');
      c.plus.classList.remove('is-up');
      if (c.kind === 'app') setDigits(c.n, c.a.app);
      settle(c);
      if (c.kind === 'rem') c.b.setAttribute('aria-label', `${c.r.name}, removed: ${g1(c.r.left)} left behind. Press to clear it.`);
    });
    root.classList.remove('is-true', 'is-left-in');
    setDigits(finderEl, finderNow()); setDigits(totalEl, finderNow());
    counts();
    show(TRASH);
  }

  // ---- motion
  let inside = false, hover = false, mine = false, played = false, tNow = 0, filmT = 0, icPx = 64, liftPx = 76;
  const amp = new Spring(0, 3, 1);           // the bob fades in and out instead of stopping dead
  const springs = (c) => (c.kind === 'app' ? [c.arr, c.h, c.up, c.hov, c.bn] : [c.arr, c.h]);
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
      const arr = c.arr.x, upx = c.up.x;
      // dragged to the Trash, the icon rises into the Trash above it and grows small; removed by oort clean, it draws
      // down into the line together with what hangs below
      const tr = c.way === 'trash', cl = c.way === 'clean';
      const lift = tr ? upx * (icPx + liftPx) : 0;
      const y = b * (1 - upx) - (1 - arr) * 26 - c.hov.x * 4 * (1 - upx) - lift;
      const sc = cl ? 1 - upx * 0.82 : tr ? 1 - upx * 0.62 : 1;
      c.buoy.style.transform = `translate3d(0,${y.toFixed(2)}px,0) scale(${sc.toFixed(3)})`;
      c.buoy.style.opacity = (Math.min(1, arr * 1.6) * (tr ? 1 - Math.max(0, (upx - 0.7) / 0.3) : 1 - Math.max(0, (upx - 0.45) / 0.5))).toFixed(3);
      c.wet.style.transform = `translate3d(0,${(-y / sc).toFixed(2)}px,0)`;
      c.wet.style.opacity = (1 - Math.min(1, upx * 3)).toFixed(3);
      const bn = Math.max(0, c.bn.x);
      c.bin.style.opacity = Math.min(1, bn).toFixed(3);
      c.bin.style.transform = `translate3d(-50%,${((1 - bn) * 10 + (tr && upx > 0.85 ? 2 : 0)).toFixed(2)}px,0)`;
      const land = Math.max(0, Math.min(1, arr)) * (1 - upx);
      c.ring.style.opacity = (land * (0.55 + 0.45 * picked + 0.25 * c.hov.x)).toFixed(3);
      c.ring.style.transform = `scale(${(1 + b * 0.02 + (1 - Math.min(1, arr)) * 0.4).toFixed(3)},1)`;
    }
  }
  function jumpAll() {
    for (const c of cols) for (const s of springs(c)) s.jump(s === c.hov ? 0 : s.to);
    draw();
  }

  // the intro: icons land, then app after app the part below comes down while the figure rolls
  function intro() {
    apps.forEach((c, i) => T.later(i * 18, () => { c.arr.to = 1; }));
    rems.forEach((c) => { c.arr.to = 1; });
    let run = finderNow();
    apps.forEach((c, i) => T.later(DROP0 + i * DROP, () => {
      c.h.to = 1;
      setDigits(c.n, truth(c.a));
      run += below(c.a);
      setDigits(totalEl, r1(run));
    }));
    const t1 = DROP0 + apps.length * DROP;
    T.later(t1 + 40, () => root.classList.add('is-true'));
    rems.forEach((c, i) => T.later(t1 + 200 + i * 120, () => { c.h.to = 1; }));
    // the removed apps' words show once their blocks have come down, so none is cut by the line on the way
    T.later(t1 + 200 + rems.length * 120 + 480, () => root.classList.add('is-left-in'));
  }
  // the still end of the intro, at once
  function tell() {
    T.clear();
    reset();
    root.classList.add('is-true', 'is-left-in');
    cols.forEach((c) => { c.arr.to = 1; c.h.to = 1; });
    apps.forEach((c) => setDigits(c.n, truth(c.a), { instant: true }));
    figures({ instant: true });
    counts({ instant: true });
    jumpAll();
  }

  // the film: each step waits while the piece is not free (out of view, pointed at, focused, a hidden tab)
  const free = () => inside && !hover && !held(root) && !document.hidden && !still.matches && !mine;
  function at(ms, fn) {
    // a step of this run of the film, at ms from its start
    const run = filmT;
    const go = () => { if (run !== filmT) return; if (free()) fn(); else T.later(700, go); };
    T.later(ms, go);
  }
  function film() {
    filmT++;
    const t0 = 0;
    intro();
    at(t0 + PICK2_AT, () => show(CLEAN));
    at(t0 + CLEAN_AT, () => clean(CLEAN));
    at(t0 + TRASH_AT, () => { show(TRASH); toTrash(TRASH); });
    at(t0 + LEFT_AT, () => clearAll());
    at(t0 + RESET_AT, () => { reset(); T.later(AGAIN, () => { if (free()) film(); else wait(); }); });
  }
  // after a visitor's press, or while not free: put everything back once the piece has been left alone
  let idleRun = 0;
  function wait() {
    const run = ++idleRun;
    const check = () => {
      if (run !== idleRun) return;
      if (inside && !hover && !held(root) && !document.hidden && !still.matches && performance.now() - lastTouch >= IDLE) {
        mine = false; T.clear(); reset(); T.later(AGAIN, film);
      } else T.later(1000, check);
    };
    T.later(1000, check);
  }

  // ---- the visitor's hand
  let lastTouch = 0;
  const touch = () => {
    lastTouch = performance.now();
    if (!mine && !still.matches) { mine = true; filmT++; wait(); }
  };
  function act(fn) {
    touch();
    fn();
    line.textContent = pickA.textContent ? `${pickNm.textContent}. ${pickA.textContent}` : '';
    if (still.matches) jumpAll();
    T.wake();
  }
  apps.forEach((c) => {
    c.b.addEventListener('click', () => act(() => {
      if (c.state === 'here' || c.state === 'trash') clean(c);
      else show(c);
    }));
    c.b.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { c.hov.to = 1; show(c); } });
    c.b.addEventListener('pointerleave', () => { c.hov.to = 0; T.wake(); });
    c.b.addEventListener('focus', () => { show(c); apps.forEach((x) => { x.b.tabIndex = x === c ? 0 : -1; }); });
  });
  rems.forEach((c) => c.b.addEventListener('click', () => act(() => {
    clearLeft(c);
    pickNm.textContent = c.r.name; pickA.textContent = `What it left is cleared. ${g1(c.r.left)}.`;
    apps.forEach((x) => x.b.classList.remove('is-pick'));
    parts.toggleAttribute('data-none', true);
  })));
  bandA.addEventListener('keydown', (e) => {
    const i = apps.indexOf(pick), n = apps.length;
    const to = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key];
    if (to === undefined) return;
    e.preventDefault();
    apps[(to + n) % n].b.focus();
  });
  field.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') hover = true; });
  field.addEventListener('pointerleave', () => { hover = false; lastTouch = Math.max(lastTouch, performance.now() - IDLE + 4000); T.wake(); });
  root.addEventListener('focusin', () => { if (mine) lastTouch = performance.now(); });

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
    // the water ends with the section: it fades out on its own, and nothing hangs past the piece
    const endA = wide.matches ? P.height : Math.min(P.height, phone.matches ? A.bottom - P.top + 24 : Math.max(A.bottom, R.bottom) - P.top);
    seaA.style.top = `${topA}px`; seaA.style.height = `${Math.max(0, endA - topA)}px`;
    if (phone.matches) {
      const topR = R.top - P.top + lr;
      seaR.style.top = `${topR}px`; seaR.style.height = `${Math.max(0, Math.min(P.height, R.bottom - P.top + 24) - topR)}px`;
    }
    icPx = parseFloat(cs.getPropertyValue('--ic')) || 64;
    liftPx = parseFloat(cs.getPropertyValue('--lift')) || 76;
    const u = parseFloat(cs.getPropertyValue('--u')) || 30;
    root.querySelectorAll('.wl-b').forEach((b) => {
      const h = b.gbv * u;
      b.classList.toggle('is-room', h >= 40);
      b.classList.toggle('is-thin', h >= 18 && h < 40);
    });
  }

  // ---- start
  root.classList.add('wl-js');
  apps.forEach((c) => { c.b.tabIndex = c === TRASH ? 0 : -1; });
  reset();
  setDigits(finderEl, finderNow(), { instant: true }); setDigits(totalEl, finderNow(), { instant: true });
  apps.forEach((c) => setDigits(c.n, c.a.app, { instant: true }));
  counts({ instant: true });
  layout();
  new ResizeObserver(layout).observe(piece);
  new ResizeObserver(layout).observe(up);
  if (still.matches) tell();
  draw();
  inView(bandA, (on) => {
    inside = on;
    if (on && !played) { played = true; if (still.matches) tell(); else film(); }
    T.wake();
  }, 0.4);
  still.addEventListener('change', () => { if (still.matches) { filmT++; idleRun++; mine = false; tell(); } T.wake(); });
  root.addEventListener('focusout', () => T.wake());
  document.addEventListener('visibilitychange', () => { if (!document.hidden) T.wake(); });
}
