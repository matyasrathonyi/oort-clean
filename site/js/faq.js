// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// FAQ: a classic accordion, one answer open at a time. This script never reads or writes the scroll position.
//
// 1. The section's height (.fq-wrap) is reserved for the list's tallest state by faq-early.js at the end of the
//    section, before the first paint and without waiting for this file, so the page below the FAQ never
//    moves, not even when this file arrives late.
// 2. A click (pointer, Enter or Space) sets the new state and animates every answer that changes or is still moving,
//    all from their current heights, over one duration with one easing, started together. The list's total height
//    is then a blend of two settled states, so it never exceeds the reserve, and a closing and an opening answer
//    move in step, so the rows between them glide. A click during a change retargets from where everything is.
//    One read pass per click; the animations themselves run without script (Web Animations), no work per frame.
// 3. Clicking the open question closes it. Focus is never moved. Reduced motion: every change lands at once.
// 4. The accordion's look is .fq-acc on the section, set early by faq-early.js (again here, in
//    case it did not run). Once the handlers are attached, the questions get their aria-expanded and the section
//    .fq-ready; without that by DOMContentLoaded the inline script shows every answer again (faq.css).
const sec = document.getElementById('answers');
if (sec) init(sec);

function init(sec) {
  sec.classList.add('fq-acc');
  const list = sec.querySelector('.fq-list');
  const items = [...list.querySelectorAll('.fq-item')];
  const qs = items.map((it) => it.querySelector('.fq-q'));
  const as = items.map((it) => it.querySelector('.fq-a'));
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const style = getComputedStyle(sec);
  const DUR = parseFloat(style.getPropertyValue('--fq-t')) || 280;
  const EASE = style.getPropertyValue('--ease').trim() || 'ease-out';
  const anims = new Map();
  let open = items.findIndex((it) => it.classList.contains('is-on'));

  // ---- 2. one change, every moving answer on one clock
  const go = (next) => {
    const prev = open;
    open = next;
    const moving = (k) => anims.has(k) || k === prev || k === next;
    // the one read pass: where every moving answer is now, and the open one's natural height
    const from = as.map((a, k) => (moving(k) ? a.getBoundingClientRect().height : 0));
    const to = as.map((a, k) => (k === next ? a.firstElementChild.getBoundingClientRect().height : 0));
    // writes
    items.forEach((it, k) => {
      if (!moving(k)) return;
      it.classList.toggle('is-on', k === next);
      qs[k].setAttribute('aria-expanded', k === next);
    });
    as.forEach((a, k) => {
      if (!moving(k)) return;
      anims.get(k)?.cancel();
      anims.delete(k);
      if (reduce.matches || Math.abs(from[k] - to[k]) < .5) { a.classList.remove('is-moving'); return; }
      a.classList.add('is-moving');
      const an = a.animate([{ height: `${from[k]}px` }, { height: `${to[k]}px` }], { duration: DUR, easing: EASE });
      anims.set(k, an);
      an.onfinish = () => { if (anims.get(k) === an) { anims.delete(k); a.classList.remove('is-moving'); } };
    });
  };

  list.addEventListener('click', (e) => {
    const q = e.target.closest('.fq-q');
    if (!q) return;
    const i = qs.indexOf(q);
    go(open === i ? -1 : i);
  });
  qs.forEach((q, k) => q.setAttribute('aria-expanded', k === open));
  sec.classList.add('fq-ready');
}
