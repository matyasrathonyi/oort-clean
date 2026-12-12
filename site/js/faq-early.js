// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Runs at the top of the questions section, before its list is parsed: it gives the section the accordion's look
// (.fq-acc: answers closed, the plus), so the page never shows every answer open first. faq.js marks the section
// .fq-ready once its handlers are attached; if it has not when the document is parsed, the look is taken away again
// and every answer shows, as without script.
(function () {
  var s = document.getElementById('answers');
  if (!s) return;
  s.classList.add('fq-acc');
  document.addEventListener('DOMContentLoaded', function () {
    if (!s.classList.contains('fq-ready')) s.classList.remove('fq-acc');
  });
})();
