// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import { FREE, GO } from './sample.js';
import { still, icon, setDigits, play, progress, smooth } from './motion.js';

const scene = document.querySelector('.scene');
const stream = scene.querySelector('.stream');
const available = document.querySelector('.available');
const readout = available.parentElement;
const collector = scene.querySelector('.collector');
const front = scene.querySelector('.front');
const papers = [...scene.querySelectorAll('.photo,.paper,.song')];
const kinds = ['caches', 'globe', 'caches'];
const pieces = Array.from({length: 21}, (_, i) => {
  const tile = document.createElement('span');
  tile.hidden = true;
  tile.className = 'scrap';
  tile.append(icon(kinds[i % kinds.length]));
  stream.append(tile);
  return {tile, lane: (i * 7 % 11 - 5) / 5, size: .45 + i % 4 * .2};
});
let previous;
play(scene, t => {
  const refill = progress(t, 5200, 850);
  const open = smooth(progress(t, 0, 420)) - smooth(progress(t, 2250, 520));
  const bounce = Math.sin(progress(t, 2300, 530) * Math.PI);
  front.style.transform = `rotateX(${-14 - open * 13 + bounce * 4}deg)`;
  papers.forEach((p, i) => {
    p.style.transform = `translateY(${-open * 6 + bounce * (i+1)}%) rotate(${(i-1)*open*5}deg)`;
  });
  let collected = 0;
  pieces.forEach(({tile, lane, size}, i) => {
    const p = progress(t, 160 + i * 76, 860);
    collected += smooth(progress(p, .68, .32));
    const x = 33 + 54 * (.65 * p + .35 * p * p);
    const arc = Math.sin(Math.PI * p);
    const y = arc * (lane * 17 - 4);
    const scale = size * arc * (1.14 - p * .45);
    if (p === 0 || p === 1) {
      if (!tile.hidden) tile.hidden = true;
      return;
    }
    tile.hidden = false;
    tile.style.transform = `translate(${x}cqw,${y}cqw) scale(${scale}) rotate(${lane * 95 * p}deg)`;
  });
  const clean = collected / pieces.length;
  collector.style.transform = `scale(${1 + .085 * Math.sin(clean * Math.PI) + .09 * bounce}) rotate(${-6 * open}deg)`;
  // Dissolve to the beginning instead of counting reclaimed space back down.
  readout.style.opacity = smooth(Math.abs(2 * refill - 1));
  const value = (FREE + GO * (refill < .5 ? clean : 0)).toFixed(1);
  if (value !== previous) setDigits(available, previous = value, {last: clean === 1 && !refill, instant: still.matches || refill > 0});
}, 2800, 5200, 6560);
