#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""oort clean's menu bar glyph on the 16 grid, in the family of oort's menu bar marks.

The family: the oort mark's three discs on the rising diagonal (a near disc 4.5 round at the lower left, a middle
and a far disc trailing to the upper right), one tone, each disc cut back by the gap GAP = 1 around the disc in front
of it, every tip a cut leaves rounded at RO = 1. The two far discs never change; a state or a product shows its sign
in the near disc's place at the disc's full size. oort clean's sign is the disk in use: the near disc as a pie with
one slice cut out (the free space), the slice's two tips blunt.

Usage: python3 icons/src/menubar.py      (OUTDIR=<folder> writes there; default icons/svg/menubar)
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from geo import Arc, Line, circle, diff, fillet_shape, svg  # noqa: E402

OUT = os.environ.get('OUTDIR') or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'svg',
                                               'menubar')

S = 0.3            # the mark's 64 grid scaled to the 16 grid
GAP = 1.0
RO, RI = 1.0, 0.45
NEAR = (5.5, 10.5)
NEAR_R = 15 * S


def mark(x, y):
    """a point of the 64 grid mark, placed so its near disc lands on NEAR"""
    return (NEAR[0] + (x - 23.1) * S, NEAR[1] + (y - 39.9) * S)


MID, MID_R = mark(35.5, 22.2), 10 * S
FAR, FAR_R = mark(49.3, 15.8), 6.6 * S


def soft(shape, ro=RO, ri=RI):
    return fillet_shape(shape, ro, ri)


def back_parts():
    """the middle and far discs, each cut back by the gap around the disc in front of it"""
    mid_disc = [[Arc(MID, MID_R, 0.3, math.pi), Arc(MID, MID_R, 0.3 + math.pi, math.pi)]]
    mid = soft(diff(mid_disc, circle(NEAR, NEAR_R + GAP)))
    far = soft(diff(circle(FAR, FAR_R), circle(MID, MID_R + GAP)))
    return mid, far


SLICE = 90.0     # degrees: the free slice cut out of the near disc, a quarter
SLICE_AT = 45.0   # its middle, clockwise on screen from 3 o'clock: the lower right. Cut toward the middle disc (upper right), the slice ran into the gap and the pie read as a C at 1x.


def pie(c=NEAR, r=NEAR_R, cut=SLICE, at=SLICE_AT):
    a0, a1 = math.radians(at + cut / 2), math.radians(at - cut / 2 + 360)
    p0 = (c[0] + r * math.cos(a0), c[1] + r * math.sin(a0))
    p1 = (c[0] + r * math.cos(a1), c[1] + r * math.sin(a1))
    return soft([[Line(c, p0), Arc(c, r, a0, a1 - a0), Line(p1, c)]], RO, RI)


ICONS = {}


def icon(name):
    def deco(f):
        ICONS[name] = f
        return f
    return deco


@icon('menubar-clean')
def menubar_clean():
    mid, far = back_parts()
    return [(far + mid + pie(), 1)]


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, f in ICONS.items():
        with open(os.path.join(OUT, name + '.svg'), 'w') as fh:
            fh.write(svg(f(), 16))
    print('wrote', len(ICONS), 'menu bar glyphs')


if __name__ == '__main__':
    main()
