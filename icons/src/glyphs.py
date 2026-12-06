#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""The oort icon set: state marks, bare glyphs and half, on the 24 grid.

Usage: OUTDIR=<folder> python3 icons/src/glyphs.py [name ...]

Numbers in grid units (24 grid), the hand of build.py:
  W  = 2     the one weight: every knocked-out line and every bare glyph bar, round ends, bends are arcs
  G  = 1.5   the passing gap between a front part and the part behind it
  T  = 0.45  the one second tone (opacity)
  R  = 9     the one coin radius: done, attention, paused are full-tone coins with the glyph knocked out; the
             rings (waiting, working, attention-outline) have the same outer radius, so every state mark is the
             same size. 9 lands the coin edge on whole pixels at 16 px (3 and 21 become 2 and 14).
  corners: tips left by a cut rounded at 1, concave corners 0.75.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from geo import (Arc, Line, circle, diff, fillet_shape, path_fillet, rrect, stroke, svg, union,  # noqa: E402
                 reverse)

OUT = os.environ.get('OUTDIR')   # every mark of this file, for a look; the library itself is written by export.py
W = 2.0
G = 1.5
T = 0.45
RO = 1.0
RI = 0.75
R = 9.0
C = (12.0, 12.0)


# ---------------------------------------------------------------- helpers (local; geo.py is not mine to edit)

def soft(shape, ro=RO, ri=RI):
    return fillet_shape(shape, ro, ri)


def bar(p0, p1, w=W):
    return stroke([Line(p0, p1)], w)


def bent(points, rb, w=W):
    return stroke(path_fillet(points, rb), w)


def holes(shape, *hs):
    out = list(shape)
    for h in hs:
        for c in h:
            out.append(reverse(c))
    return out


def ring(r_out, w=W, c=C):
    return holes(circle(c, r_out), circle(c, r_out - w))


def rot_pt(p, a, c=C):
    s, k = math.sin(a), math.cos(a)
    x, y = p[0] - c[0], p[1] - c[1]
    return (c[0] + x * k - y * s, c[1] + x * s + y * k)


def rot_seg(s, a, c=C):
    if isinstance(s, Line):
        return Line(rot_pt(s.a, a, c), rot_pt(s.b, a, c))
    return Arc(rot_pt(s.c, a, c), s.r, s.a0 + a, s.sw)


def rotate(shape, a, c=C):
    """exact rotation of a shape's lines and arcs (the coordinates are baked in; no transform attribute)"""
    return [[rot_seg(s, a, c) for s in contour] for contour in shape]


def mirror_x(points, cx=12.0):
    return [(2 * cx - x, y) for x, y in points]


def ring_arc(r_mid, a0, sw, w=W, c=C):
    return stroke([Arc(c, r_mid, a0, sw)], w)


def bbox(shape):
    xs, ys = [], []
    for contour in shape:
        for s in contour:
            for i in range(17):
                p = s.point(i / 16)
                xs.append(p[0])
                ys.append(p[1])
    return min(xs), min(ys), max(xs), max(ys)


def centred(points, rb, axis='xy'):
    """shift an open centre line so the ink box of its stroke sits on (12, 12)"""
    x0, y0, x1, y1 = bbox(bent(points, rb))
    dx = 12 - (x0 + x1) / 2 if 'x' in axis else 0
    dy = 12 - (y0 + y1) / 2 if 'y' in axis else 0
    return [(x + dx, y + dy) for x, y in points]


ICONS = {}


def icon(name):
    def deco(f):
        ICONS[name] = f
        return f
    return deco


# ---------------------------------------------------------------- state marks

def coin(*glyph):
    return [(holes(circle(C, R), *glyph), 1)]


# the check inside the coin: the bare check's drawing, smaller
COIN_CHECK = [(7.75, 12.4), (10.6, 15.25), (16.25, 9)]
COIN_CHECK_RB = 2.5   # the coin's ink corner inside the bend is 2.5 - 1 = 1.5 (1.75 left 0.75: a point at 16 px)


@icon('done')
def done():
    return coin(bent(COIN_CHECK, COIN_CHECK_RB))


def exclamation(top, bottom, dot_y, dot_r=1.3):
    return soft(union(bar((12, top), (12, bottom)), circle((12, dot_y), dot_r)))


@icon('attention')
def attention():
    return coin(exclamation(7.25, 12.5, 16.25))


@icon('attention-outline')
def attention_outline():
    # the quiet version: the coin opened to a ring of the one weight, the same exclamation mark held inside it
    # with clear air all round (1.5 from the ring above, more below). Chosen over a second-tone coin with the
    # mark in front: on the 16 px 1x rasters that one read as the attention coin greyed out, and on the blue band
    # its pale disc fought the white text; the ring keeps the mark whole and is plainly lighter.
    return [(ring(R) + exclamation(7.5, 12.25, 15.9, 1.25), 1)]


@icon('paused')
def paused():
    return coin(bar((9.5, 8.25), (9.5, 15.75)), bar((14.5, 8.25), (14.5, 15.75)))


@icon('waiting')
def waiting():
    return [(ring(R), 1)]


# working: a progress ring caught mid turn. The full-tone arc is the long part (260 degrees from twelve o'clock,
# clockwise, round ends), so with the second tone gone it still reads as a ring with a bite out of it: open, so
# not `waiting` (the closed ring), and without a head, so not `restore`. The short remainder is the track behind,
# in the second tone, cut back so 1.5 of air shows past each round end (measured between the end caps).
WORK_FROM = -90.0
WORK_SPAN = 260.0


@icon('working')
def working():
    rm = R - W / 2
    a0 = math.radians(WORK_FROM)
    sw = math.radians(WORK_SPAN)
    front = ring_arc(rm, a0, sw)
    gap_a = 2 * math.asin((W + G) / (2 * rm))
    back = ring_arc(rm, a0 + sw + gap_a, 2 * math.pi - sw - 2 * gap_a)
    return [(back, T), (front, 1)]


@icon('switch-off')
def switch_off():
    # a switch that is off, all in full tone: the track a capsule outline of the one weight, the knob a solid disc
    # in its left end, held off the outline by the gap. Single tone on purpose: the track is what makes it a switch,
    # so it may not be the second tone. (Tried: the track's free inside in the second tone read as a second, pale
    # knob at 16 px; a solid capsule with the knob as a hole read as a switch turned on.) The box 1.5 to 22.5 by
    # 4.5 to 19.5 lands the outline's outer edges on whole pixels at 16 px (1 to 15, 3 to 13); the round ends
    # overshoot the live area by 0.5.
    x0, x1, y0, y1 = 1.5, 22.5, 4.5, 19.5
    tr = (y1 - y0) / 2
    track = holes(rrect(x0, y0, x1, y1, tr), rrect(x0 + W, y0 + W, x1 - W, y1 - W, tr - W))
    kr = tr - W - G
    knob = circle((x0 + tr, 12.0), kr)
    return [(track, 1), (knob, 1)]


# ---------------------------------------------------------------- bare glyphs (single tone, weight 2)

ARM = 7.0  # half length of the plus and the minus on the centre line (ink 4 to 20)


def plus_shape():
    return soft(union(bar((12 - ARM, 12), (12 + ARM, 12)), bar((12, 12 - ARM), (12, 12 + ARM))))


@icon('plus')
def plus():
    return [(plus_shape(), 1)]


@icon('cross')
def cross():
    # exactly the plus turned 45 degrees about (12, 12), so the website can animate one into the other
    return [(rotate(plus_shape(), math.pi / 4), 1)]


@icon('minus')
def minus():
    return [(bar((12 - ARM, 12), (12 + ARM, 12)), 1)]


CHECK_PTS = [(4.75, 12.5), (9.5, 17.25), (19.25, 7.0)]
CHECK_RB = 2.5   # at 2.0 the bend came out as a one pixel point at 16 px 1x; 2.5 gives it a flat bottom


@icon('check')
def check():
    return [(bent(centred(CHECK_PTS, CHECK_RB), CHECK_RB), 1)]


CHEV = [(9.0, 5.5), (15.5, 12.0), (9.0, 18.5)]  # points right
CHEV_RB = 3.0   # at 2.0 the chevrons' corner was a one pixel point at 16 px 1x


@icon('chevron')
def chevron():
    return [(bent(centred(CHEV, CHEV_RB, 'x'), CHEV_RB), 1)]


@icon('back')
def back():
    return [(bent(mirror_x(centred(CHEV, CHEV_RB, 'x')), CHEV_RB), 1)]


@icon('chevron-down')
def chevron_down():
    pts = [(y, x) for x, y in centred(CHEV, CHEV_RB, 'x')]  # transpose: right becomes down
    return [(bent(pts, CHEV_RB), 1)]


ARROW_RB = 3.25   # the head must be blunt; at 2.0 its tip was a one pixel point at 16 px 1x


@icon('arrow-right')
def arrow_right():
    # a shaft and a two-stroke head of the one weight; the head's bend is the tip, an arc
    tip_x, arm = 19.5, 6.25
    head = path_fillet([(tip_x - arm, 12 - arm), (tip_x, 12), (tip_x - arm, 12 + arm)], ARROW_RB)
    shape = soft(union(stroke(head, W), bar((4.5, 12), (tip_x - 1.25, 12))))
    x0, _, x1, _ = bbox(shape)
    dx = 12 - (x0 + x1) / 2
    head = path_fillet([(tip_x - arm + dx, 12 - arm), (tip_x + dx, 12), (tip_x - arm + dx, 12 + arm)], ARROW_RB)
    shape = soft(union(stroke(head, W), bar((4.5 + dx, 12), (tip_x - 1.25 + dx, 12))))
    return [(shape, 1)]


# ---------------------------------------------------------------- half

HALF_RO = 1.5   # the four tips the middle cut leaves (at 1 they still read as points)
HALF_R = 7.0  # smaller than a status coin: it stands in a table column beside the bare check and cross


@icon('half')
def half():
    disc = circle(C, HALF_R)
    lh = soft(diff(disc, rrect(12 - G / 2, -5, 40, 40, 0)), HALF_RO)
    rh = soft(diff(disc, rrect(-20, -5, 12 + G / 2, 40, 0)), HALF_RO)
    return [(rh, T), (lh, 1)]


def main():
    only = sys.argv[1:]
    if not OUT:
        sys.exit('set OUTDIR to write every mark of this file; icons/src/export.py writes the library')
    os.makedirs(OUT, exist_ok=True)
    n = 0
    for name, f in ICONS.items():
        if only and name not in only:
            continue
        layers = [(s, o) for s, o in f() if s]
        with open(os.path.join(OUT, name + '.svg'), 'w') as fh:
            fh.write(svg(layers, 24))
        n += 1
    print('wrote', n, 'icons to', os.path.relpath(OUT))


if __name__ == '__main__':
    main()
