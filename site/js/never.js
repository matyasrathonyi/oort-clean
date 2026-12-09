// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "What it never does": each word is struck through when it comes into view, one after another (90 ms apart), by
// one class on its item; css/sections.css draws the line. Without this file, and under reduced motion, every word
// is struck from the start.
const list = document.querySelector('.nv-list');
if (list && 'IntersectionObserver' in window && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
  const items = [...list.children];
  list.classList.add('nv-js');
  let n = 0;
  const io = new IntersectionObserver((es) => {
    for (const e of es) {
      if (!e.isIntersecting) continue;
      io.unobserve(e.target);
      setTimeout(() => e.target.parentElement.classList.add('is-in'), 90 * n++);
      setTimeout(() => { n = Math.max(0, n - 1); }, 400);
    }
  }, { threshold: .9 });
  items.forEach((it) => io.observe(it.querySelector('.nv-word')));
}
