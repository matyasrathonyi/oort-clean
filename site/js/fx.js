// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Icon reactions with real springs, taken over from the oort website.
// Each element with data-fx has one target: 0 at rest, 1 while a fine pointer hovers it, 2 for a moment from
// pointer down (at least PRESS_MIN ms, longer while held, at most PRESS_MAX ms), then 1 or 0. Every part inside it
// marked data-fx-part (or the icon itself if none is marked) follows the target with a damped spring,
//   x'' = stiff * (target - x) - damp * x'
// integrated in fixed 1/240 s steps, starting from its current value and velocity, so any interruption is smooth.
// The value goes to the unitless custom property --fx-p on the part only; the section's CSS turns it into a
// transform. Per part: data-fx-stiff, data-fx-damp, data-fx-delay (ms). Going back down (a release) the damping is
// raised by RELEASE, so parts ease home softly instead of bouncing past rest.
// One animation frame loop for the page, running only while a spring moves or a press is held. Writes only, no
// layout reads. Delegated listeners on the document, so icons added later work. Never prevents default, never moves
// focus. Icons inside a real control (link, button) are skipped. Nothing under reduced motion.
const STIFF = 220, DAMP = 18, RELEASE = 1.35;
const PRESS_MIN = 120, PRESS_MAX = 600;
const STEP = 1 / 240, MAX_DT = 1 / 20;
const fine = matchMedia("(hover: hover) and (pointer: fine)");
const still = matchMedia("(prefers-reduced-motion: reduce)");
const icons = new WeakMap();   // element -> icon state
const active = new Set();      // icons that move or are pressed
let raf = 0, last = 0, acc = 0;

const iconOf = (node) => {
  const el = node instanceof Element ? node.closest("[data-fx]") : null;
  if (!el || el.parentElement?.closest("a, button, summary, label, [role='button']")) return null;
  let icon = icons.get(el);
  if (!icon) {
    const marked = el.querySelectorAll("[data-fx-part]");
    const parts = [...(marked.length ? marked : [el])].map((p) => ({
      el: p, x: 0, v: 0, target: 0, next: 0, at: 0, out: "", soft: false,
      stiff: +p.dataset.fxStiff || STIFF, damp: +p.dataset.fxDamp || DAMP, delay: +p.dataset.fxDelay || 0,
    }));
    icon = { el, parts, hover: false, press: null, target: 0 };
    icons.set(el, icon);
  }
  return icon;
};

const goal = (icon, now) => {
  const p = icon.press;
  if (p && (now - p.at < PRESS_MIN || (!p.up && now - p.at < PRESS_MAX))) return 2;
  icon.press = null;
  return icon.hover ? 1 : 0;
};

const retarget = (icon, now) => {
  const t = goal(icon, now);
  if (t === icon.target) return;
  icon.target = t;
  for (const part of icon.parts) { part.next = t; part.at = now + part.delay; }
  if (t) icon.el.setAttribute("data-fx-state", t === 2 ? "click" : "hover");
  else icon.el.removeAttribute("data-fx-state");
};

const wake = (icon, now) => {
  retarget(icon, now);
  active.add(icon);
  if (!raf) { last = now; acc = 0; raf = requestAnimationFrame(frame); }
};

function frame(now) {
  acc += Math.min((now - last) / 1000, MAX_DT);
  last = now;
  const steps = Math.floor(acc / STEP);
  acc -= steps * STEP;
  for (const icon of active) {
    retarget(icon, now);
    let moving = !!icon.press;
    for (const s of icon.parts) {
      if (s.next !== s.target && now >= s.at) { s.soft = s.next < s.target; s.target = s.next; }
      const damp = s.soft ? s.damp * RELEASE : s.damp;
      for (let i = 0; i < steps; i++) {
        s.v += (s.stiff * (s.target - s.x) - damp * s.v) * STEP;
        s.x += s.v * STEP;
      }
      const rest = s.next === s.target && Math.abs(s.target - s.x) < 0.001 && Math.abs(s.v) < 0.01;
      if (rest) { s.x = s.target; s.v = 0; }
      else moving = true;
      const out = rest && !s.target ? "" : s.x.toFixed(4);
      if (out !== s.out) {
        s.out = out;
        if (out) s.el.style.setProperty("--fx-p", out); else s.el.style.removeProperty("--fx-p");
      }
    }
    if (!moving) active.delete(icon);
  }
  raf = active.size ? requestAnimationFrame(frame) : 0;
}

document.addEventListener("pointerenter", (e) => {
  if (still.matches || e.pointerType === "touch" || !fine.matches || !e.target.matches?.("[data-fx]")) return;
  const icon = iconOf(e.target);
  if (icon) { icon.hover = true; wake(icon, performance.now()); }
}, true);

document.addEventListener("pointerleave", (e) => {
  const icon = e.target.matches?.("[data-fx]") && icons.get(e.target);
  if (icon && icon.hover) { icon.hover = false; wake(icon, performance.now()); }
}, true);

document.addEventListener("pointerdown", (e) => {
  if (still.matches) return;
  const icon = iconOf(e.target);
  if (!icon) return;
  if (e.pointerType === "touch") icon.hover = false;
  icon.press = { id: e.pointerId, at: performance.now(), up: false };
  wake(icon, icon.press.at);
}, true);

const release = (e) => {
  for (const icon of active) {
    if (icon.press && icon.press.id === e.pointerId) icon.press.up = true;
  }
};
document.addEventListener("pointerup", release, true);
document.addEventListener("pointercancel", release, true);

still.addEventListener("change", () => {
  if (!still.matches) return;
  cancelAnimationFrame(raf);
  raf = 0;
  active.clear();
  for (const el of document.querySelectorAll("[data-fx]")) {
    const icon = icons.get(el);
    if (!icon) continue;
    icon.hover = false; icon.press = null; icon.target = 0;
    el.removeAttribute("data-fx-state");
    for (const s of icon.parts) {
      s.x = s.v = s.target = s.next = 0; s.out = ""; s.soft = false;
      s.el.style.removeProperty("--fx-p");
    }
  }
});

// Focus rings are for the keyboard only: after a pointer click the browser's :focus-visible shows none, and a clicked
// control keeps its focus, so a screen magnifier or a switch user stays where they were and the next Tab goes on from
// there. (A later key press, even Shift alone, makes the browser light the ring on it: the visitor now uses the
// keyboard.) Two kinds of control still give their focus up after a pointer click (detail > 0), because their sections
// read focus inside them as "the keyboard is here": the hero's legend entries (hero.js does not resume the demo while
// the focus is in the legend) and the race film's controls (race.css keeps them shown while the focus is inside).
// Take a selector out once its section tells a click from the keyboard itself.
const GIVES_UP_FOCUS = ".hr-in, .rc-ctl button";
document.addEventListener("click", (e) => {
  if (!e.detail || !(e.target instanceof Element)) return;
  const el = e.target.closest(GIVES_UP_FOCUS);
  if (!el) return;
  // after the control's own handlers have run, whatever they do with the event
  setTimeout(() => { if (document.activeElement === el) el.blur(); }, 0);
}, true);
