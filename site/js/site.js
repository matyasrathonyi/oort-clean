// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The page's own script: the Download buttons, and the hero's sample disk. It sends nothing and stores nothing.
import { RELEASE } from './release.js';

// ---- 1. The download. The page is written for "not released yet"; a release in js/release.js turns it on.
// A release counts only when it is whole: an https address, a version, and a checksum of 64 hex digits.
const released = typeof RELEASE.url === 'string' && /^https:\/\//.test(RELEASE.url)
  && typeof RELEASE.version === 'string' && RELEASE.version !== ''
  && typeof RELEASE.sha256 === 'string' && /^[0-9a-f]{64}$/i.test(RELEASE.sha256);
if (released) {
  document.querySelector('[data-unreleased]')?.remove();
  for (const a of document.querySelectorAll('[data-download]')) {
    a.href = RELEASE.url;
    a.removeAttribute('aria-disabled');
    const label = a.querySelector('[data-download-label]');
    if (label) label.textContent = 'Download for Mac';
  }
  const note = document.querySelector('[data-release-note]');
  if (note) {
    const p = document.createElement('p');
    p.className = 'ft-sum';
    const build = RELEASE.build ? ` (${RELEASE.build})` : '';
    p.append(`Version ${RELEASE.version}${build}. SHA-256 of the download: `);
    const code = document.createElement('code');
    code.textContent = RELEASE.sha256.toLowerCase();
    p.append(code);
    note.before(p);
  }
}

// ---- 2. The hero's box: a sample Mac's disk. One press of "Can go" cleans it: the orange part folds away and the
// free space grows. Another press puts it back. Untouched, it cleans once by itself, a moment after it is in view.
// Reduced motion: no clean by itself, and a press lands at once (hero.css). The state is one class on the box.
const hero = document.querySelector('.hr-hero');
const box = document.getElementById('mac');
const press = box?.querySelector('button.hr-in');
if (hero && box && press) {
  let timer = 0;
  const set = (on) => {
    box.classList.toggle('is-clean', on);
    press.setAttribute('aria-pressed', String(on));
    press.setAttribute('aria-label', on ? 'Put the junk back' : 'Clean the junk');
  };
  press.addEventListener('click', () => {
    clearTimeout(timer);
    timer = -1;
    set(!box.classList.contains('is-clean'));
  });
  hero.classList.add('hr-js');
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches && 'IntersectionObserver' in window) {
    const io = new IntersectionObserver((entries) => {
      if (timer === -1) { io.disconnect(); return; }
      if (entries.some((e) => e.isIntersecting)) {
        if (!timer) timer = setTimeout(() => { io.disconnect(); if (document.visibilityState === 'visible') set(true); }, 2200);
      } else {
        clearTimeout(timer);
        timer = 0;
      }
    }, { threshold: .9 });
    io.observe(box);
  }
}
