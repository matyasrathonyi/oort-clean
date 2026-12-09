// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Apps: the app's grid of tiles, with the sample Mac's four apps. Every figure is in the markup (data-app,
// data-sup, data-cache, data-all, in GB).
// When the grid comes into view the tiles stand at the size of the app alone; then, one tile after another (140 ms
// apart), the bar in the tile fills with its three parts and its figure rolls to the true size, and the rail's
// figure rolls with them from the apps alone to the apps with what belongs to them. It plays once per visit to the
// section. A tile pointed at is outlined and its parts are named on the line under the grid; a press gives by 3
// percent. Reduced motion: the true sizes stand from the start.

const root = document.getElementById('apps-demo');
if (root) {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const box = root.querySelector('.ap-box'), total = root.querySelector('.ap-total'), detail = root.querySelector('.ap-detail');
  const setDigits = (el, v, o) => (el.digitsSet ? el.digitsSet(v, o)
    : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v));
  const gb = (v) => (v >= 1 ? `${+v.toFixed(2)} GB` : `${Math.round(v * 1000)} MB`);
  const tiles = [...root.querySelectorAll('.ap-t')].map((el) => ({
    el, name: el.querySelector('.ap-nm').textContent, n: el.querySelector('.ap-n'), bars: [...el.querySelectorAll('.ap-bar > i')],
    app: +el.dataset.app, sup: +el.dataset.sup, cache: +el.dataset.cache, all: +el.dataset.all,
  }));
  const alone = +tiles.reduce((s, t) => s + t.app, 0).toFixed(1), all = +tiles.reduce((s, t) => s + t.all, 0).toFixed(1);
  const timers = [];
  const clear = () => { while (timers.length) clearTimeout(timers.pop()); };

  // a tile's bar: its parts as shares of its true size (the gaps between the parts come out of the last one)
  function bar(t, full) {
    const parts = full ? [t.app, t.sup, t.cache] : [t.app, 0, 0];
    t.bars.forEach((b, i) => { b.style.width = `${((parts[i] / t.all) * 100).toFixed(2)}%`; });
  }
  function state(full, instant) {
    clear();
    const o = instant || still.matches ? { instant: true } : undefined;
    root.classList.toggle('is-alone', !full);
    if (!full || o) { tiles.forEach((t) => { bar(t, full); setDigits(t.n, full ? t.all : t.app, o || { instant: true }); }); setDigits(total, full ? all : alone, o || { instant: true }); return; }
    let sum = alone;
    tiles.forEach((t, i) => timers.push(setTimeout(() => {
      bar(t, true);
      setDigits(t.n, t.all);
      sum = +(sum + t.all - t.app).toFixed(1);
      setDigits(total, sum, i === tiles.length - 1 ? { last: true } : undefined);
    }, 140 * i)));
  }

  let hot = null;
  function point(t) {
    if (t === hot) return;
    hot?.el.classList.remove('is-hot');
    hot = t;
    t?.el.classList.add('is-hot');
    detail.firstElementChild.textContent = t ? t.name : '';
    detail.lastElementChild.textContent = t
      ? [`${t.name}.app ${gb(t.app)}`, t.sup ? `Support files ${gb(t.sup)}` : '', t.cache ? `Caches ${gb(t.cache)}` : ''].filter(Boolean).join(', ')
      : '';
  }
  tiles.forEach((t) => {
    t.el.addEventListener('pointerenter', (e) => { if (e.pointerType !== 'touch') point(t); });
    t.el.addEventListener('pointerleave', () => point(null));
    t.el.addEventListener('pointerdown', () => {
      point(t);
      if (still.matches) return;
      t.el.classList.add('is-press');
      setTimeout(() => t.el.classList.remove('is-press'), 140);
    });
  });

  box.classList.add('is-live');
  if (still.matches || !('IntersectionObserver' in window)) state(true, true);
  else {
    state(false, true);
    let played = false;
    new IntersectionObserver((es) => {
      const e = es[es.length - 1];
      // most of the grid is in view (or it fills most of a small screen) before it plays
      const seen = e.intersectionRatio >= .55 || e.intersectionRect.height >= innerHeight * .6;
      if (seen && !played) { played = true; timers.push(setTimeout(() => state(true), 700)); }
      else if (!e.isIntersecting && e.intersectionRatio === 0 && played) { played = false; state(false, true); }
    }, { threshold: [0, .55] }).observe(box);
  }
  still.addEventListener('change', () => { if (still.matches) state(true, true); });
}
