// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Tool cleanups: the list picks a rule, the stage types its command and shows its two sentences. Every word comes
// from the markup, which holds the app's own rules; this file adds no text of its own except the tick's line.
// The list plays by itself while the section is in view: a rule's command is typed (26 ms a character), "The tool
// decides what goes." settles in, and after a rest the next rule is shown. A press on a rule makes the list the
// visitor's; after a quiet spell with no focus inside, it plays again. Arrow keys move between rules.
// Reduced motion: nothing plays by itself and a command stands whole at once.

const root = document.getElementById('tools-demo');
if (root) {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const items = [...root.querySelectorAll('.tl-it')];
  const typed = root.querySelector('.tl-typed'), fw = root.querySelector('.tl-fw'), fy = root.querySelector('.tl-fy'), ts = root.querySelector('.tl-ts'), read = root.querySelector('.tl-read');
  const data = items.map((it) => ({
    btn: it.querySelector('.tl-b'), cmd: it.querySelector('.tl-c').textContent, what: it.querySelector('.tl-w').textContent,
    why: it.querySelector('.tl-y').textContent, ticked: it.dataset.ticked === '1',
  }));
  const CHAR = 26, REST = 3400, QUIET = 12000;
  let cur = -1, timer = 0, swap = 0, auto = 0, quiet = 0, mine = false, onScreen = false;

  function show(i, instant) {
    clearTimeout(timer); clearTimeout(swap);
    cur = i;
    const d = data[i], hard = instant || still.matches;
    items.forEach((it, j) => { it.classList.toggle('is-on', j === i); data[j].btn.setAttribute('aria-pressed', j === i ? 'true' : 'false'); });
    root.classList.remove('is-ran');
    if (read) read.textContent = d.cmd;   // the command whole, for a screen reader: the typed line is a picture
    const facts = () => {
      fw.textContent = d.what; fy.textContent = d.why;
      ts.textContent = d.ticked ? 'Ticked for you when it is due.' : 'Listed. It runs only if you tick it.';
      root.classList.toggle('is-ticked', d.ticked);
      root.classList.remove('is-swap');
    };
    if (hard) { typed.textContent = d.cmd; facts(); root.classList.add('is-ran'); return; }
    root.classList.add('is-swap');
    swap = setTimeout(facts, 200);
    typed.textContent = '';
    let n = 0;
    const type = () => {
      typed.textContent = d.cmd.slice(0, ++n);
      if (n < d.cmd.length) timer = setTimeout(type, CHAR);
      else timer = setTimeout(() => root.classList.add('is-ran'), 260);
    };
    timer = setTimeout(type, 240);
  }
  const stop = () => { clearTimeout(auto); auto = 0; };
  function play() {
    stop();
    if (mine || !onScreen || still.matches || document.hidden) return;
    auto = setTimeout(() => { show((cur + 1) % data.length); play(); }, 240 + data[Math.max(0, cur)].cmd.length * CHAR + REST);
  }
  function pick(i) {
    mine = true; stop();
    show(i);
    clearTimeout(quiet);
    quiet = setTimeout(function again() { if (root.contains(document.activeElement)) { quiet = setTimeout(again, QUIET); return; } mine = false; play(); }, QUIET);
  }
  data.forEach((d, i) => {
    d.btn.addEventListener('click', () => pick(i));
    d.btn.addEventListener('keydown', (e) => {
      const to = e.key === 'ArrowDown' ? i + 1 : e.key === 'ArrowUp' ? i - 1 : -1;
      if (to < 0 || to >= data.length || (e.key !== 'ArrowDown' && e.key !== 'ArrowUp')) return;
      e.preventDefault();
      data[to].btn.focus();
      pick(to);
    });
  });
  root.classList.add('tl-js');
  show(0, true);
  if ('IntersectionObserver' in window) {
    let first = true;
    new IntersectionObserver((es) => {
      onScreen = es[es.length - 1].isIntersecting;
      if (onScreen && first && !still.matches) { first = false; show(0); }
      if (onScreen) play(); else stop();
    }, { threshold: .4 }).observe(root.querySelector('.tl-stage'));
  }
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : play()));
  still.addEventListener('change', () => { if (still.matches) { stop(); show(Math.max(0, cur), true); } else play(); });
}
