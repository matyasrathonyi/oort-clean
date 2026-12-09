// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Junk section: the app's pile and its clean, drawn loose on the page in the app's own frame (632 by 383 pt).
//
// The sample Mac is the Map section's ("A 256 GB Mac, nearly full"); every tile's place is measured on the app's
// render of Junk (2x pixels, origin 560, 274). The orange tiles are what rebuilds by itself and is ticked; the pale
// ones stay. Each tile's sentence on the line under the pile is the first sentence of its rule's "what" (rules.json).
//
// The clean is the app's scene (docs/DESIGN.md, section 5): the ticked tiles leave into the disk picture, each
// heading for the place where the block given back opens, shrinking to a fifth while it fades; what is not ticked
// fades in place; the disk is one row of blocks in true proportion; the block given back opens from nothing while
// the used part gives up the same width, so the row is always the whole disk; its figure stands in a callout above
// it and settles 8 pt down; "Free now" rolls. "Done" brings the pile back: its tiles grow out of their centres,
// biggest first, 18 ms apart.
// Motion: the app's critically damped spring, 38 rad/s, for every block and for the clean's one progress.
// The scene plays by itself while the section is in view (the pile rests, the clean, the result rests, the pile
// comes back). A press on the button makes it the visitor's; after a quiet spell it plays again. It never plays
// by itself while the keyboard's focus is on the button, and the result is read out only after a visitor's press.
// Reduced motion: nothing plays by itself and a press lands at once.

const root = document.getElementById('junk-demo');
if (root) init(root);

function init(root) {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const q = (s) => root.querySelector(s);
  const box = q('.jk-box'), pic = q('.jk-pic');
  if (!box || !pic) return;

  const OX = 560, OY = 274, MW = 632, MH = 383, GAP = 3, LANE = 34;
  const DISK = 245.11, FREE = 9.4, CAN_GO = 12.45;
  // the pile: [name, figure, GB, ticked, icon, x0, y0, x1, y1, the rule's sentence]
  const PILE = [
    ['Old iOS device support', '4.3 GB', 4.3, true, 'phone', 560, 274, 1197, 655, 'Symbol files Xcode copies from each iOS version a device ran. The two newest are kept.'],
    ['App caches', '4.15 GB', 4.15, true, 'caches', 560, 672, 1197, 1039, 'Files apps keep in their cache folder so they start or load faster.'],
    ['Xcode build data', '4 GB', 4, true, 'code', 1214, 274, 1823, 643, 'Build products, indexes and logs Xcode keeps for each project.'],
    ['Old installers in Downloads', '2.1 GB', 2.1, false, 'download', 1214, 660, 1513, 1039, 'Disk images and installer packages in Downloads older than 14 days.'],
    ['Trash', '1.1 GB', 1.1, false, 'trash', 1530, 660, 1823, 857, 'Items already moved to the Trash.'],
    ['Stale project folders', '900 MB', .9, false, 'folder', 1530, 874, 1823, 1039, 'Dependency and build folders of projects nobody has touched for 30 days.'],
  ];
  // the disk, left to right: what is on it, what is given back, what was already free. [key, name, GB before, GB after]
  const BANDS = [
    ['files', 'Your files', 112.2, 112.2], ['apps', 'Apps', 50.1, 50.1], ['dev', 'Developer and tools', 26.8, 18.5],
    ['system', 'macOS and system', 46.61, 42.46, '39.96 GB'], ['go', '', 0, CAN_GO], ['free', 'Already free', FREE, FREE],
  ];
  // The system band is as wide as the app draws it: macOS and system with the 2.5 GB of used space no scan can add
  // up. Its figure is the Map's.
  const GO = BANDS.findIndex((b) => b[0] === 'go');

  const setDigits = (el, v, o) => (el.digitsSet ? el.digitsSet(v, o)
    : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v));
  const icon = (name) => {
    const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('focusable', 'false');
    const u = document.createElementNS('http://www.w3.org/2000/svg', 'use');
    u.setAttribute('href', `#a-${name}`);
    s.append(u);
    return s;
  };

  // ---- the tiles and the bands
  const mk = (cls) => { const e = document.createElement('div'); e.className = cls; pic.append(e); return e; };
  const blank = () => ({ cur: [0, 0, 0, 0], vel: [0, 0, 0, 0], to: [0, 0, 0, 0], at: 0, op: 1, opTo: 1, out: '' });
  const tiles = PILE.map(([name, figure, gb, ticked, ic, x0, y0, x1, y1, what]) => {
    const t = { ...blank(), name, figure, gb, ticked, what, rest: [(x0 - OX) / 2, (y0 - OY) / 2, (x1 - x0 + 1) / 2, (y1 - y0 + 1) / 2] };
    t.el = mk(`a-b jk-t${ticked ? ' is-go' : ' is-pale'}`);
    const lab = document.createElement('span'); lab.append(name);
    const f = document.createElement('b'); f.textContent = figure; lab.append(f);
    t.el.append(lab, icon(ic));
    return t;
  });
  const bands = BANDS.map(([key, name, a, b, label]) => {
    const d = { ...blank(), key, name, a, b, label };
    d.el = mk(`a-b jk-d jk-d-${key}`);
    if (name) {
      const lab = document.createElement('span'); lab.append(name);
      d.fig = document.createElement('b'); lab.append(d.fig);
      d.el.append(lab);
    }
    return d;
  });
  const call = mk('jk-call'), stem = mk('jk-stem');
  call.textContent = `+${CAN_GO} GB`;

  const put = (b) => {
    const [x, y, w, h] = b.cur;
    const out = `${x.toFixed(2)},${y.toFixed(2)},${w.toFixed(2)},${h.toFixed(2)},${b.op.toFixed(3)}`;
    if (out === b.out) return;
    b.out = out;
    const s = b.el.style;
    s.transform = `translate(calc(var(--pt) * ${x.toFixed(2)}),calc(var(--pt) * ${y.toFixed(2)}))`;
    s.width = `calc(var(--pt) * ${Math.max(0, w).toFixed(2)})`;
    s.height = `calc(var(--pt) * ${Math.max(0, h).toFixed(2)})`;
    s.opacity = b.op >= .999 ? '' : b.op.toFixed(3);
    s.visibility = b.op <= .001 ? 'hidden' : '';
    // a label shows only within 10 percent of the block's resting size
    if (b.rest) b.el.classList.toggle('is-bare', Math.abs(w - b.rest[2]) > .1 * b.rest[2] || Math.abs(h - b.rest[3]) > .1 * b.rest[3]);
  };
  const centre = (r, k = 0) => [r[0] + r[2] / 2 * (1 - k), r[1] + r[3] / 2 * (1 - k), r[2] * k, r[3] * k];

  // ---- the disk's row at progress k of the clean (0: before, 1: after), in the frame under the callout's lane
  function row(k) {
    const sizes = BANDS.map(([, , a, b]) => a + (b - a) * k);
    // the seam before the block given back opens with it
    const open = Math.min(1, (sizes[GO] / CAN_GO) * 6);
    const room = MW - GAP * (BANDS.length - 2 + open), per = room / DISK;
    let x = 0;
    return sizes.map((s, i) => {
      const r = [x, LANE, s * per, MH - LANE];
      x += s * per + (i === GO ? GAP * open : GAP);
      return r;
    });
  }

  // ---- the springs: critically damped, fixed 1/240 s steps; K is the clean's one progress
  const OMEGA = 38, H = 1 / 240;
  const K = { x: 0, v: 0, to: 0 }, SHOW = { x: 0, v: 0, to: 0 };   // SHOW: the disk picture in the frame (0 the pile, 1 the disk)
  let raf = 0, last = 0, acc = 0, clock = 0, events = [];
  const later = (ms, fn) => { events.push([clock + ms, fn]); events.sort((a, b) => a[0] - b[0]); wake(); };
  const crit = (s, w = OMEGA) => { s.v += (w * w * (s.to - s.x) - 2 * w * s.v) * H; s.x += s.v * H; };
  const restful = (s) => Math.abs(s.to - s.x) < 1e-3 && Math.abs(s.v) < 1e-2;
  function stepTile(t) {
    if (clock < t.at) return false;
    let rest = true;
    for (let i = 0; i < 4; i++) {
      t.vel[i] += (OMEGA * OMEGA * (t.to[i] - t.cur[i]) - 2 * OMEGA * t.vel[i]) * H;
      t.cur[i] += t.vel[i] * H;
      if (Math.abs(t.to[i] - t.cur[i]) > .05 || Math.abs(t.vel[i]) > 1) rest = false;
    }
    // opacity follows the same clock: 200 ms, or 120 ms for what fades in place
    const d = (H * 1000) / (t.fade || 200);
    if (t.op !== t.opTo) { t.op = t.opTo > t.op ? Math.min(t.opTo, t.op + d) : Math.max(t.opTo, t.op - d); rest = false; }
    return rest;
  }
  function draw() {
    tiles.forEach(put);
    const at = row(K.x), show = Math.min(1, Math.max(0, SHOW.x));
    bands.forEach((d, i) => { d.cur = at[i]; d.op = i === GO ? (K.x > .004 ? show : 0) : show; put(d); });
    // the callout: over the middle of the block given back, kept inside the frame; it fades in and settles 8 pt
    // down over the last part of the roll
    const g = at[GO], mid = g[0] + g[2] / 2, late = Math.min(1, Math.max(0, (K.x - .55) / .45)), e = late * late * (3 - 2 * late);
    call.style.transform = `translate(calc(var(--pt) * ${Math.min(MW - 44, Math.max(44, mid)).toFixed(2)} - 50%),calc(var(--pt) * ${(-8 + 8 * e).toFixed(2)}))`;
    call.style.opacity = stem.style.opacity = (e * show).toFixed(3);
    stem.style.transform = `translate(calc(var(--pt) * ${(mid - 1).toFixed(2)}),calc(var(--pt) * ${(24 + (-8 + 8 * e)).toFixed(2)}))`;
  }
  function frame(now) {
    acc += Math.min(.05, (now - last) / 1000);
    last = now;
    let busy = false;
    while (acc >= H) {
      acc -= H; clock += H * 1000;
      while (events.length && events[0][0] <= clock) events.shift()[1]();
      busy = false;
      for (const t of tiles) if (!stepTile(t)) busy = true;
      crit(K); crit(SHOW, 30);
      if (!restful(K) || !restful(SHOW)) busy = true;
    }
    draw();
    raf = busy || events.length ? requestAnimationFrame(frame) : 0;
    if (!raf) { K.x = K.to; SHOW.x = SHOW.to; draw(); }
  }
  function wake() { if (!raf) { last = performance.now(); acc = 0; raf = requestAnimationFrame(frame); } }

  // ---- what the page says beside the frame
  const btn = q('.jk-clean'), num = q('.jk-n'), nowN = q('.jk-now-n'), live = q('.jk-live-say'), under = q('.jk-under');
  const sayDefault = under.querySelector('.jk-say').textContent;
  // the width of one figure in the rail's number, for its blank leading position
  const figure = () => {
    const p = document.createElement('span');
    p.textContent = '0';
    p.style.cssText = 'position:absolute;visibility:hidden;font-variant-numeric:tabular-nums';
    num.append(p);
    const w = p.getBoundingClientRect().width;
    p.remove();
    return num.digitsSet ? w : 0;
  };
  let state = 'pile', mine = false;   // pile, freeing, freed; mine: the visitor pressed, so the scene is theirs
  function setState(s, instant) {
    state = s;
    root.classList.toggle('is-freed', s === 'freed');
    root.classList.toggle('is-freeing', s === 'freeing');
    btn.textContent = s === 'pile' ? `Clean ${CAN_GO} GB` : 'Done';
    // off while the clean runs, but still holding the keyboard's focus
    btn.setAttribute('aria-disabled', s === 'freeing' ? 'true' : 'false');
    btn.setAttribute('aria-label', s === 'pile' ? `Clean ${CAN_GO} GB of junk on the sample Mac` : 'Put the sample back');
    const free = s === 'pile' ? FREE : +(FREE + CAN_GO).toFixed(2);
    const o = instant || still.matches ? { instant: true } : undefined;
    setDigits(num, free, o); setDigits(nowN, free, o);
    nudge(free);
  }
  const nudge = (free) => { num.style.marginLeft = free < 10 ? `${-figure()}px` : ''; };

  // the result is read out only after a visitor's own press, never while the scene plays by itself
  const tell = () => { if (mine) live.textContent = `${CAN_GO} GB freed. ${(FREE + CAN_GO).toFixed(2)} GB free now.`; };
  function clean(instant) {
    point(null);
    events = [];
    const hard = instant || still.matches;
    setState(hard ? 'freed' : 'freeing', hard);
    const target = row(1)[GO];
    tiles.forEach((t, i) => {
      t.fade = t.ticked ? 200 : 120;
      t.opTo = 0;
      // a ticked tile heads for the place of the block given back and shrinks to a fifth while it fades
      if (t.ticked) { const c = centre(target); t.to = [c[0] - t.rest[2] * .1, c[1] - t.rest[3] * .1, t.rest[2] * .2, t.rest[3] * .2]; t.at = clock + 30 * i; }
      if (hard) { t.cur = t.to.slice(); t.vel = [0, 0, 0, 0]; t.op = 0; }
    });
    SHOW.to = 1; K.to = 1;
    if (hard) { SHOW.x = K.x = 1; SHOW.v = K.v = 0; draw(); tell(); return; }
    K.to = 0;
    later(260, () => { K.to = 1; });
    later(900, () => { setState('freed'); tell(); });
    wake();
  }
  function back(instant) {
    events = [];
    const hard = instant || still.matches;
    setState('pile', hard);
    live.textContent = '';
    SHOW.to = 0; K.to = 0;
    // the pile arrives: each tile grows out of its centre, biggest first, 18 ms apart
    tiles.slice().sort((a, b) => b.gb - a.gb).forEach((t, i) => {
      t.fade = 200; t.opTo = 1; t.to = t.rest.slice();
      if (hard) { t.cur = t.rest.slice(); t.vel = [0, 0, 0, 0]; t.op = 1; }
      else { t.cur = centre(t.rest); t.vel = [0, 0, 0, 0]; t.op = 0; t.at = clock + 160 + Math.min(140, 18 * i); }
    });
    if (hard) { SHOW.x = K.x = 0; SHOW.v = K.v = 0; draw(); live.textContent = ''; return; }
    wake();
  }

  // ---- the pointer: the tile pointed at is outlined and its rule's sentence takes the line under the pile
  const say = under.querySelector('.jk-say');
  let hot = null;
  function point(t) {
    if (t === hot) return;
    hot?.el.classList.remove('is-hot');
    hot = t;
    t?.el.classList.add('is-hot');
    say.textContent = t ? `${t.name}. ${t.what}` : sayDefault;
  }
  tiles.forEach((t) => {
    t.el.addEventListener('pointerenter', (e) => { if (e.pointerType !== 'touch' && state === 'pile') point(t); });
    t.el.addEventListener('pointerleave', () => point(null));
    t.el.addEventListener('pointerdown', () => {
      if (state !== 'pile') return;
      point(t);
      if (still.matches) return;
      t.el.classList.add('is-press');
      setTimeout(() => t.el.classList.remove('is-press'), 140);
    });
  });

  // ---- the scene by itself, and the visitor
  const REST_PILE = 2600, REST_FREED = 6500, QUIET = 10000;
  let auto = 0, quiet = 0, onScreen = false;
  const stop = () => { clearTimeout(auto); auto = 0; };
  // the keyboard's focus is inside: nothing changes under it by itself
  const held = () => !!root.querySelector(':focus-visible');
  function play() {
    stop();
    if (mine || held() || !onScreen || still.matches || document.hidden) return;
    auto = setTimeout(() => {
      if (held()) return;
      if (state === 'pile') clean(); else if (state === 'freed') back();
      play();
    }, state === 'pile' ? REST_PILE : REST_FREED);
  }
  btn.addEventListener('click', () => {
    if (state === 'freeing') return;
    mine = true; stop();
    if (state === 'pile') clean(); else back();
    clearTimeout(quiet);
    quiet = setTimeout(function again() { if (held()) { quiet = setTimeout(again, QUIET); return; } mine = false; play(); }, QUIET);
  });
  root.addEventListener('focusin', () => { if (held()) stop(); });
  root.addEventListener('focusout', () => setTimeout(play, 0));

  // ---- start
  box.classList.add('is-live');
  btn.removeAttribute('tabindex'); btn.disabled = false;
  tiles.forEach((t) => { t.cur = t.rest.slice(); t.to = t.rest.slice(); });
  bands.forEach((d) => { if (d.fig) d.fig.textContent = d.label || `${+d.b.toFixed(2)} GB`; });
  setState('pile', true);
  draw();
  // the rolling figures are set up by a later script and drawn in a font that may still be loading: place the
  // figure again once they stand
  const again = () => nudge(state === 'pile' ? FREE : FREE + CAN_GO);
  document.addEventListener('DOMContentLoaded', again);
  addEventListener('load', again);
  document.fonts?.ready.then(again);
  if ('IntersectionObserver' in window) {
    new IntersectionObserver((es) => { onScreen = es[es.length - 1].isIntersecting; if (onScreen) play(); else stop(); }, { threshold: .5 }).observe(box);
  }
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : play()));
  still.addEventListener('change', () => { if (still.matches) { stop(); if (state === 'freeing') clean(true); } else play(); });
}
