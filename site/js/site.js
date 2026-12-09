// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The page's own script: the Download buttons (the hero's heap is js/pile.js). It sends nothing and stores
// nothing.
import { RELEASE } from './release.js';

// ---- 1. The download. The page is written for "not released yet"; a release in js/release.js turns it on.
// A release counts only when it is whole: an https address, a version, and a checksum of 64 hex digits.
const released = typeof RELEASE.url === 'string' && /^https:\/\//.test(RELEASE.url)
  && typeof RELEASE.version === 'string' && RELEASE.version !== ''
  && typeof RELEASE.sha256 === 'string' && /^[0-9a-f]{64}$/i.test(RELEASE.sha256);
if (released) {
  document.querySelector('[data-unreleased]')?.remove();
  for (const el of document.querySelectorAll('[data-released]')) el.hidden = false;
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
