// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Runs at the end of the questions section. The reserve: .fq-wrap's minimum height is the list's tallest state,
// every question closed plus the longest answer, plus whatever else the wrap holds above and below the list. It is a
// minimum height, under the content, so nothing below the list moves when an answer opens or closes. The reserve
// overlaps the section distance: --fq-pull is what the longest answer adds to the rest picture (the first answer
// open), at most half the section distance. Read again when the list's width changes and when a font arrives.
(function () {
  var s = document.getElementById('answers');
  if (!s || !('ResizeObserver' in window)) return;
  var g = s.querySelector('.fq-wrap'), l = s.querySelector('.fq-list');
  var o = Math.max(0, [].indexOf.call(l.querySelectorAll('.fq-item'), l.querySelector('.fq-item.is-on'))), w = 0;
  function r() {
    var b = l.getBoundingClientRect(), h = l.querySelectorAll('.fq-h'), p = l.querySelectorAll('.fq-a > p');
    var sum = (parseFloat(getComputedStyle(l).rowGap) || 0) * (h.length - 1), m = 0, bot = b.bottom;
    var G = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--sec-gap')) || 0, i, c, q;
    w = b.width;
    for (i = 0; i < h.length; i++) {
      sum += h[i].getBoundingClientRect().height;
      m = Math.max(m, p[i].getBoundingClientRect().height);
    }
    for (c = g.firstElementChild; c; c = c.nextElementSibling) {
      q = c.getBoundingClientRect();
      if (q.height) bot = Math.max(bot, q.bottom + (parseFloat(getComputedStyle(c).marginBottom) || 0));
    }
    g.style.minHeight = Math.ceil(bot - g.getBoundingClientRect().top - b.height + sum + m) + 'px';
    s.style.setProperty('--fq-pull', Math.min(Math.max(m - p[o].getBoundingClientRect().height, 0), G / 2) + 'px');
  }
  new ResizeObserver(function () { if (Math.abs(l.getBoundingClientRect().width - w) > .5) r(); }).observe(l);
  document.fonts.ready.then(r);
  document.fonts.addEventListener('loadingdone', r);
})();
