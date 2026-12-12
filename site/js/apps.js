// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import { APPS } from './sample.js';
import { play, progress, smooth, setDigits, still } from './motion.js';

const app = APPS.find(a => a.id === 've');
const stage = document.querySelector('.bundle');
const editor = stage.querySelector('.editor');
const bin = stage.querySelector('.bin');
const folders = [...stage.querySelectorAll('.remnant')];
const cleaner = stage.querySelector('.collector');
const amount = document.querySelector('.residue strong span');
// The silhouettes keep the comparison legible after each item goes.
const traces = [editor, ...folders].map(item => {
  const trace = item.cloneNode(true);
  trace.classList.add('trace');
  trace.setAttribute('aria-hidden', 'true');
  stage.prepend(trace);
  return trace;
});
let previous;
const wave = x => Math.sin(x * Math.PI);

play(stage, t => {
  const trash = smooth(progress(t, 460, 750));
  const back = smooth(progress(t, 5200, 700));
  const fade = progress(trash, .76, .24);
  traces[0].style.opacity = fade - back;
  editor.style.opacity = 1 - fade + back;
  editor.style.transform = back
    ? `translateY(${(1 - back) * 12}%)`
    : `translate(${62 * trash}cqw,${-7 * wave(trash)}cqw) scale(${1 - .85 * trash}) rotate(${10 * wave(trash)}deg)`;
  bin.style.transform = `scale(${1 + .14 * wave(progress(t, 970, 440))})`;
  let left = 0;
  folders.forEach((folder, i) => {
    const take = smooth(progress(t, 1680 + (1 - i) * 510, 720));
    const show = 1 - take + back;
    const gb = i ? app.caches : app.support;
    left += gb * show;
    folder.style.opacity = show;
    traces[i + 1].style.opacity = 1 - show;
    folder.style.setProperty('--label', back || 1 - progress(take, 0, .12));
    folder.style.transform = back
      ? `translateY(${(1 - back) * 14}%)`
      : `translate(${(62 - 31 * i) * take}cqw,${-12 * wave(take)}cqw) scale(${1 - .86 * take}) rotate(${-12 * wave(take)}deg)`;
  });
  const pulse = wave(progress(t, 2380, 730));
  cleaner.style.transform = `scale(${1 + .15 * pulse}) rotate(${-8 * pulse}deg)`;
  const value = left.toFixed(1);
  if (previous !== value) setDigits(amount, previous = value, {last: !left, instant: still.matches});
}, 3110, 5200, 6600);
