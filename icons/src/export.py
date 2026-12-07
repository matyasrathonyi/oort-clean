#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""Writes oort clean's icon library from the generators: every mark the app uses as an SVG in icons/svg/, the menu
bar glyph in icons/svg/menubar/, and the Swift sources the app draws them from. Run it from anywhere:

    python3 icons/src/export.py

The Swift files hold each mark as path data on its grid (moves, lines and circular arcs, so nothing is lost from
the generator), back to front, each layer with its opacity. Do not edit them by hand.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import build  # noqa: E402
import clean  # noqa: E402
import glyphs  # noqa: E402
import menubar  # noqa: E402
from geo import Line, svg  # noqa: E402

# name: (generator, meaning). Shared marks keep the set's names and drawings unchanged.
SHARED = {
    'apps': (build, 'Apps'),
    'arrow-right': (glyphs, 'Go on, open: an arrow'),
    'attention': (glyphs, 'Needs you, failed: the state coin with an exclamation mark'),
    'check': (glyphs, 'Yes, chosen'),
    'chevron': (glyphs, 'Disclose, go in (points right)'),
    'clock': (build, 'Time, snapshots, what runs on a schedule'),
    'cloud': (build, 'The oort cloud'),
    'desktop': (build, 'The Desktop folder: a display on its stand'),
    'documents': (build, 'A document with text: the Documents folder'),
    'done': (glyphs, 'Done: the state coin with a check'),
    'download': (build, 'Downloads, installers, updates'),
    'drive': (build, 'A drive: the disk, disk images'),
    'encrypted': (build, 'Locked: a padlock'),
    'file': (build, 'A file'),
    'film': (build, 'A film: the Movies folder'),
    'folder': (build, 'A folder'),
    'half': (glyphs, 'Partly; light and dark'),
    'image': (build, 'A picture: the Pictures folder'),
    'key': (build, 'Access, permission'),
    'mail': (build, 'Mail'),
    'minus': (glyphs, 'Partly chosen'),
    'music': (build, 'Music, audio'),
    'phone': (build, 'An iPhone, devices'),
    'privacy': (build, 'Protected: a shield'),
    'search': (build, 'Search, looking'),
    'settings': (build, 'Settings'),
    'system': (build, 'The system: a cog'),
    'trash': (build, 'The Trash'),
}
NEW = {
    'app-missing': 'An app that is gone: a dashed app outline',
    'battery': 'The battery: its case, a charge and the cap',
    'box': 'A box: archives, packages, stored things',
    'caches': 'Caches and logs: plates stacked',
    'chip': 'A chip: machine learning models',
    'clean': 'Clean, Junk: a broom',
    'code': 'Source code, developer tools',
    'cube': 'A cube: virtual machines',
    'folder-add': 'Add a folder',
    'memory': 'Memory: a module with its contacts',
    'globe': 'The web, browsers',
    'info': 'About: the state coin with an i',
    'menu-bar': 'The menu bar',
    'message': 'Messages: a speech bubble',
    'more': 'More, the rest',
    'network': 'The network, in and out: an arrow down and an arrow up',
    'reload': 'Read again: an arrow round, clockwise',
    'sleep': 'Sleep: the moon',
    'terminal': 'A terminal, hidden folders',
    'tools': 'Tune up: a wrench',
    'unknown': 'Not explained: the state coin with a question mark',
}
# The marks the menu bar part's panel draws (docs/MENU-BAR.md), copied into its own module, which links nothing of
# the app's. Only these: every mark there is bytes in a small login item.
MENU_MARKS = ['arrow-right', 'battery', 'chip', 'clean', 'memory', 'network']
MENUBAR = {'menubar-clean': "oort clean in the menu bar: the oort mark, its near disc a pie with the free slice out"}


def fmt(v):
    s = ('%.3f' % v).rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s


def data(shape):
    """path data for IconPath: M x y, L x y, A cx cy r start sweep (degrees, y down), Z"""
    out = []
    for contour in shape:
        segs = [s for s in contour if s.length() > 1e-4]
        p = segs[0].start()
        out.append('M%s %s' % (fmt(p[0]), fmt(p[1])))
        for s in segs:
            if isinstance(s, Line):
                out.append('L%s %s' % (fmt(s.b[0]), fmt(s.b[1])))
            else:
                out.append('A%s %s %s %s %s' % (fmt(s.c[0]), fmt(s.c[1]), fmt(s.r), fmt(math.degrees(s.a0)),
                                                fmt(math.degrees(s.sw))))
        out.append('Z')
    return ' '.join(out)


def layers(fn):
    return [(s, o) for s, o in fn() if s]


def case_name(name):
    parts = name.replace('menubar-', '').split('-')
    return parts[0] + ''.join(p.capitalize() for p in parts[1:])


HEADER = """// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Written by icons/src/export.py from the icon generators. Do not edit by hand: change the generator and run it.
"""


def swift_layers(ls):
    return '[' + ', '.join('(%s, "%s")' % (fmt(o), data(s)) for s, o in ls) + ']'


def main():
    svg_dir = os.path.join(ROOT, 'icons', 'svg')
    os.makedirs(os.path.join(svg_dir, 'menubar'), exist_ok=True)
    marks = {}
    for name, (mod, meaning) in SHARED.items():
        marks[name] = (layers(mod.ICONS[name]), meaning, False)
    for name, meaning in NEW.items():
        marks[name] = (layers(clean.ICONS[name]), meaning, True)
    for name in sorted(marks):
        with open(os.path.join(svg_dir, name + '.svg'), 'w') as fh:
            fh.write(svg(marks[name][0], 24))
    for name in MENUBAR:
        with open(os.path.join(svg_dir, 'menubar', name + '.svg'), 'w') as fh:
            fh.write(svg(menubar.ICONS[name](), 16))

    lines = [HEADER, '/// Every mark of the oort icon set that oort clean draws, named as in the set. The drawing of each is',
             '/// in `icons/svg/<name>.svg`; `Icons.swift` draws them.',
             'public enum OortIcon: String, CaseIterable, Sendable {']
    for name in sorted(marks):
        lines.append('    /// %s%s' % (marks[name][1], ' (drawn for oort clean)' if marks[name][2] else ''))
        lines.append('    case %s = "%s"' % (case_name(name), name))
    lines.append('')
    lines.append('    /// The marks drawn for oort clean; the rest are the set\'s own, unchanged.')
    lines.append('    public static let newInClean: Set<OortIcon> = [%s]' % ', '.join('.' + case_name(n) for n in sorted(NEW)))
    lines.append('')
    lines.append('    /// The layers, back to front: opacity and path data on the 24 grid (`IconPath`).')
    lines.append('    var data: [(opacity: Double, path: String)] {')
    lines.append('        switch self {')
    for name in sorted(marks):
        lines.append('        case .%s: %s' % (case_name(name), swift_layers(marks[name][0])))
    lines.append('        }')
    lines.append('    }')
    lines.append('}')
    with open(os.path.join(ROOT, 'Sources', 'OortCleanUI', 'Design', 'OortIcon.swift'), 'w') as fh:
        fh.write('\n'.join(lines) + '\n')

    lines = [HEADER, 'import CoreGraphics', '',
             "/// The menu bar part's glyph, on the 16 grid (`icons/svg/menubar/`).",
             'public enum MenuGlyph {']
    for name in MENUBAR:
        lines.append('    /// %s' % MENUBAR[name])
        lines.append('    public static let %s: [IconLayer] = IconPath.layers(%s, grid: 16)'
                     % (case_name(name), swift_layers(menubar.ICONS[name]())))
    lines.append('}')
    lines.append('')
    lines.append("/// The marks the menu bar part's panel draws, on the 24 grid: the same path data as the app's `OortIcon` of the")
    lines.append('/// same name, and only these.')
    lines.append('public enum MenuMark: String, CaseIterable, Sendable {')
    for name in MENU_MARKS:
        lines.append('    /// %s' % marks[name][1])
        lines.append('    case %s = "%s"' % (case_name(name), name))
    lines.append('')
    lines.append('    /// The layers, back to front: opacity and path data on the 24 grid (`IconPath`).')
    lines.append('    public var data: [(opacity: Double, path: String)] {')
    lines.append('        switch self {')
    for name in MENU_MARKS:
        lines.append('        case .%s: %s' % (case_name(name), swift_layers(marks[name][0])))
    lines.append('        }')
    lines.append('    }')
    lines.append('}')
    with open(os.path.join(ROOT, 'Sources', 'OortCleanMenu', 'MenuGlyph.swift'), 'w') as fh:
        fh.write('\n'.join(lines) + '\n')
    print('wrote %d marks (%d new) and %d menu bar glyph' % (len(marks), len(NEW), len(MENUBAR)))


if __name__ == '__main__':
    main()
