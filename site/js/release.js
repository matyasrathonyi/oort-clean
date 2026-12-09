// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one place that says what the Download buttons give. A release changes this file and nothing else on the site.
//
// While `url` is null the page says plainly that oort clean is not released yet: the line at the top stays, and both
// buttons read "Coming soon" and lead nowhere. With `url`, `version` and `sha256` set, the line goes, both buttons
// become "Download for Mac" and lead to `url`, and the fine print shows the version and the checksum (js/site.js).
//
//   version   the app's version as a person reads it, for example "0.1.0"
//   build     the build number, for example "31" (optional)
//   url       the full https address of the DMG, for example a GitHub Release asset
//   sha256    the SHA-256 of that DMG, 64 hex digits, taken after stapling (docs/RELEASE.md)
export const RELEASE = {
  version: null,
  build: null,
  url: null,
  sha256: null,
};
