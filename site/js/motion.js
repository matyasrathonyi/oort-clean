// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Motion shared by the page's pieces: one spring, one fixed-step loop, and the small helpers every piece needs.
// The spring is the app's (docs/DESIGN.md, section 4): critically damped, 38 rad/s by default, so nothing
// overshoots unless a piece asks for it with a damping ratio under 1.
// Frames run only while something moves: a loop stops by itself when its step reports rest.

export const still = matchMedia('(prefers-reduced-motion: reduce)');
export const H = 1 / 240;          // s: the fixed step
export const OMEGA = 38;           // rad/s: the app's spring

// A value on a spring. `w` is the angular frequency, `z` the damping ratio (1: critical, no overshoot).
export class Spring {
  constructor(x = 0, w = OMEGA, z = 1) { this.x = x; this.v = 0; this.to = x; this.w = w; this.z = z; }
  // one fixed step; returns true when at rest
  step() {
    this.v += (this.w * this.w * (this.to - this.x) - 2 * this.z * this.w * this.v) * H;
    this.x += this.v * H;
    if (Math.abs(this.to - this.x) < 5e-4 && Math.abs(this.v) < 5e-3) { this.x = this.to; this.v = 0; return true; }
    return false;
  }
  jump(x) { this.x = this.to = x; this.v = 0; }
}

// A loop of fixed steps. `step(ms)` advances the piece by one step of H (it gets the loop's clock in ms) and
// returns true while anything still moves; `draw()` writes the frame. `wake()` starts it; it stops at rest.
// `later(ms, fn)` runs fn on the loop's own clock, so a hidden tab or a slow frame never reorders a scene.
export function ticker(step, draw) {
  let raf = 0, last = 0, acc = 0, clock = 0, events = [];
  function frame(now) {
    // a frame's time can lie before the time of the wake: such a frame steps nothing and must not end the loop
    acc += Math.min(0.05, Math.max(0, (now - last) / 1000));
    last = Math.max(last, now);
    let busy = acc < H;
    while (acc >= H) {
      acc -= H; clock += H * 1000;
      while (events.length && events[0][0] <= clock) events.shift()[1]();
      busy = step(clock) || false;
    }
    draw();
    raf = busy || events.length ? requestAnimationFrame(frame) : 0;
  }
  const wake = () => { if (!raf) { last = performance.now(); acc = 0; raf = requestAnimationFrame(frame); } };
  return {
    wake,
    later(ms, fn) { events.push([clock + ms, fn]); events.sort((a, b) => a[0] - b[0]); wake(); },
    clear() { events = []; },
    get clock() { return clock; },
  };
}

// Calls fn(true) when at least `share` of el is in view (or el fills most of a small screen), fn(false) when none
// of it is. Without IntersectionObserver the piece counts as in view.
export function inView(el, fn, share = 0.5) {
  if (!('IntersectionObserver' in window)) { fn(true); return; }
  let on = false;
  new IntersectionObserver((es) => {
    const e = es[es.length - 1];
    const seen = e.intersectionRatio >= share || e.intersectionRect.height >= innerHeight * 0.6;
    if (seen && !on) { on = true; fn(true); } else if (!e.isIntersecting && on) { on = false; fn(false); }
  }, { threshold: [0, share] }).observe(el);
}

// Writes a figure through the rolling digits when js/digits.js has set the element up, plainly otherwise.
export const setDigits = (el, v, o) => (el.digitsSet ? el.digitsSet(v, o)
  : (el.textContent = typeof v === 'number' ? v.toFixed(+el.dataset.digitsDec || 0) : v));

// An icon from the page's sprite of the app's marks (the second sprite in index.html, ids "a-<name>").
export function icon(name) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('focusable', 'false'); s.setAttribute('aria-hidden', 'true');
  const u = document.createElementNS('http://www.w3.org/2000/svg', 'use');
  u.setAttribute('href', `#a-${name}`);
  s.append(u);
  return s;
}

// True while the keyboard's focus is inside el: nothing may change under it by itself.
export const held = (el) => !!el.querySelector(':focus-visible');
