#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""The marks oort clean added to the set, on the 24 grid, in the hand of build.py and glyphs.py: weight W = 2 for
every knocked-out line and bare glyph bar, the gap G = 1.5 between parts, no sharp corner (outer at least 1, inner
at least 0.75, every tip a cut leaves at least 1.5), live area 2 to 22. Single tone unless a part truly sits behind.

Usage: python3 icons/src/clean.py [name ...]     (OUTDIR=<folder> writes there; default icons/svg)
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from geo import Arc, Line, add, circle, diff, inter_, mul, polygon, positive, reverse, rrect, stroke, svg, union, unit  # noqa: E402
from build import (CUT, G, KB, RI, RO, RT, T, TIP_R, W, bar, bent, holes, rounded_poly, soft, tabbed,  # noqa: E402
                   restore)
from glyphs import ARROW_RB, C, R, coin, exclamation, rotate  # noqa: E402
from geo import path_fillet  # noqa: E402

OUT = os.environ.get('OUTDIR') or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'svg')

ICONS = {}


def icon(name):
    def deco(f):
        ICONS[name] = f
        return f
    return deco


def mirror(shape, cx=12.0):
    """the shape mirrored left to right about x = cx, each contour reversed so outer stays outer"""
    out = []
    for contour in shape:
        m = []
        for s in contour:
            if isinstance(s, Line):
                m.append(Line((2 * cx - s.a[0], s.a[1]), (2 * cx - s.b[0], s.b[1])))
            else:
                m.append(Arc((2 * cx - s.c[0], s.c[1]), s.r, math.pi - s.a0, -s.sw))
        out.append(reverse(m))
    return out


# ---------------------------------------------------------------- places

@icon('clean')
def clean(head_top=10.5, head_bottom=22.5, top_w=8.0, bottom_w=15.5, handle_w=3.25, band=3.25):
    # a broom, single tone, drawn upright and turned 45 degrees: a handle, the gap, a brush head that widens to its
    # foot, its binding told by one line cut across it. Cutting the bristles apart as well read as a hand at 16 px.
    hx = 12.0
    handle = bar((hx, 1.0), (hx, head_top - G - handle_w / 2), handle_w)
    head = soft(polygon([(hx - top_w / 2, head_top), (hx + top_w / 2, head_top), (hx + bottom_w / 2, head_bottom),
                         (hx - bottom_w / 2, head_bottom)]), 1.5, RI)
    head = soft(diff(head, bar((hx - 12, head_top + band), (hx + 12, head_top + band), W)), CUT, RT)
    return [(rotate(handle + head, math.radians(45), (12.0, 12.0)), 1)]


@icon('box')
def box():
    # a storage box, single tone like trash: a lid wider than the body, the gap, the body with a handle slot cut
    lid = rrect(2.5, 4.0, 21.5, 9.0, 1.5)
    body = rrect(4.0, 9.0 + G, 20.0, 20.5, 2.75)
    return [(lid + holes(body, bar((9.5, 14.25), (14.5, 14.25))), 1)]


def plate(cy, hw=9.5, hh=4.75, r=1.75):
    return rounded_poly([(12 - hw, cy), (12, cy - hh), (12 + hw, cy), (12, cy + hh)], r)


@icon('caches')
def caches(ys=(7.75, 12.0, 16.25)):
    # three plates stacked, seen from above: the top one whole, each one under it cut back by the gap around the
    # one above, so it shows as a band. Single tone: every plate is in front of the next.
    top, mid, low = (plate(y) for y in ys)
    def grow(y):
        return rounded_poly([(2.5, y), (12, y - 4.75), (21.5, y), (12, y + 4.75)], 1.75, inset=-G)
    mid = soft(diff(mid, grow(ys[0])), 1.5, RI)
    low = soft(diff(low, grow(ys[1])), 1.5, RI)
    return [(top + mid + low, 1)]


@icon('code')
def code(arm=5.25, rb=2.5):
    # source code: two angle brackets and a slash, bare glyphs of the one weight
    lt = [(8.25, 12 - arm), (3.25, 12.0), (8.25, 12 + arm)]
    left = bent(lt, rb)
    right = bent([(24 - x, y) for x, y in lt], rb)
    slash = bar((14.0, 5.0), (10.0, 19.0))
    return [(left + right + slash, 1)]


@icon('cube')
def cube(r=10.0, ro=2.0):
    # a cube in three faces, single tone: a hexagon split into its top and two side faces, the gap between them
    v = [(12 + r * math.cos(math.radians(a)), 12 + r * math.sin(math.radians(a))) for a in (-90, -30, 30, 90, 150, 210)]
    k = (12.0, 12.0)
    faces = [[k, v[5], v[0], v[1]], [k, v[1], v[2], v[3]], [k, v[3], v[4], v[5]]]
    out = []
    for f in faces:
        out += rounded_poly(f, ro, inset=G / 2)
    return [(out, 1)]


@icon('sleep')
def sleep(r=9.0, bite=(16.5, 7.5), bite_r=7.25):
    # the moon: a disc with a larger bite out of its upper right, its two horns blunt
    return [(soft(diff(circle((11.5, 12.5), r), circle(bite, bite_r)), TIP_R, RI), 1)]


@icon('message')
def message():
    # a speech bubble, single tone: a round panel with a short blunt tail at its lower left
    panel = rrect(2.5, 3.5, 21.5, 17.5, 6.0)
    tail = polygon([(5.0, 13.0), (11.0, 16.0), (4.5, 21.0)])
    return [(soft(union(panel, tail), 1.5, 1.5), 1)]


@icon('terminal')
def terminal():
    # a terminal window, single tone: a panel with a prompt and a cursor cut out
    panel = rrect(2.5, 4.0, 21.5, 20.0, 3.25)
    prompt = bent([(7.0, 8.75), (10.5, 12.0), (7.0, 15.25)], KB)
    return [(holes(panel, prompt, bar((12.75, 15.25), (17.0, 15.25))), 1)]


@icon('more')
def more(r=2.25):
    # more, the rest: three dots
    return [(circle((4.75, 12), r) + circle((12, 12), r) + circle((19.25, 12), r), 1)]


def question():
    c, r = (12.0, 9.5), 2.75
    a1 = math.radians(60)
    arc = Arc(c, r, math.pi, math.pi + a1)
    end = arc.end()
    t = arc.tangent(1)
    stem_end = add(end, mul(t, 1.25))
    line = Line(end, stem_end)
    hook = stroke([arc, line], W)
    return soft(union(hook, circle((12.0, 16.5), 1.3)))


@icon('unknown')
def unknown():
    # not known, not explained: a question mark cut out of the state coin
    return coin(question())


@icon('info')
def info():
    # about: an i cut out of the state coin (the attention coin's exclamation mark turned over)
    return coin(exclamation(11.25, 16.75, 7.75))


@icon('globe')
def globe(r=9.25, half_w=3.0):
    # the web, a globe drawn in lines of the one weight: the rim, the equator, and one meridian, a lens through the
    # poles
    c = (12.0, 12.0)
    rm = r - W / 2
    rim = holes(circle(c, r), circle(c, r - W))
    k = (rm * rm - half_w * half_w) / (2 * half_w)   # the meridian arcs' centres stand k off the axis
    rr = k + half_w
    span = math.asin(rm / rr)
    left = stroke([Arc((12 + k, 12), rr, math.pi - span, 2 * span)], W)
    right = stroke([Arc((12 - k, 12), rr, -span, 2 * span)], W)
    eq = bar((12 - rm, 12), (12 + rm, 12))
    return [(soft(union(rim, left, right, eq), RO, RI), 1)]


@icon('chip')
def chip(x0=6.0, x1=18.0, r=2.5, pin=2.0):
    # a chip: a square body with two pins on each side, fused to it
    body = rrect(x0, x0, x1, x1, r)
    pins = []
    for p in (9.5, 14.5):
        pins += [bar((p, x0), (p, 2.0 + pin / 2), pin), bar((p, x1), (p, 22.0 - pin / 2), pin),
                 bar((x0, p), (2.0 + pin / 2, p), pin), bar((x1, p), (22.0 - pin / 2, p), pin)]
    return [(soft(union(body, *pins), RO, RI), 1)]


@icon('tools')
def tools(hc=(15.5, 8.5), hr=5.75, jaw=3.5, handle_w=3.5, tail=(5.0, 19.0)):
    # a wrench, single tone: a round head with an open jaw at the upper right, a straight handle down to the lower
    # left with a round end
    d = unit((1, -1))
    head = circle(hc, hr)
    handle = bar(hc, tail, handle_w)
    jaw_cut = bar(add(hc, mul(d, 1.0)), add(hc, mul(d, 10)), jaw)
    return [(soft(diff(union(head, handle), jaw_cut), CUT, RI), 1)]


@icon('reload')
def reload():
    # read again: restore's arrow round, turned the other way (clockwise)
    return [(mirror(s), o) for s, o in restore()]


@icon('menu-bar')
def menu_bar():
    # the menu bar: a screen whose top edge is a thick bar, the screen below it open
    return [(holes(rrect(2.5, 4.0, 21.5, 20.0, 3.25), rrect(4.5, 9.5, 19.5, 18.0, 1.25)), 1)]


@icon('folder-add')
def folder_add():
    # add a folder: the folder's front panel with a plus cut out; the back panel as in folder
    from build import folder
    layers = folder()
    back, front = layers[0][0], layers[1][0]
    cx, cy, a = 12.0, 15.0, 2.75
    plus = soft(union(bar((cx - a, cy), (cx + a, cy)), bar((cx, cy - a), (cx, cy + a))), RO, RT)
    return [(back, T), (holes(front, plus), 1)]


@icon('app-missing')
def app_missing(x0=3.0, x1=21.0, r=5.0, cut=2.75):
    # an app that is gone: an app's rounded square drawn as a dashed outline of the one weight
    ring = holes(rrect(x0, x0, x1, x1, r), rrect(x0 + W, x0 + W, x1 - W, x1 - W, r - W))
    cuts = [bar((12, -2), (12, 26), cut), bar((-2, 12), (26, 12), cut),
            bar((-2, -2), (26, 26), cut), bar((26, -2), (-2, 26), cut)]
    return [(soft(diff(ring, *cuts), 0.9, RI), 1)]


# ---------------------------------------------------------------- the menu bar part's readings

@icon('memory')
def memory(x0=2.0, x1=22.0, y0=5.0, y1=15.5, r=2.5, pins=(16.75, 20.0)):
    # memory: a module seen flat, its body with two chips cut out, and its row of contacts under it, split by the
    # notch that keys it
    body = holes(rrect(x0, y0, x1, y1, r), rrect(5.0, 8.0, 10.75, 12.5, RT), rrect(13.25, 8.0, 19.0, 12.5, RT))
    left = rrect(x0 + 1.0, pins[0], 13.25, pins[1], 1.0)
    right = rrect(13.25 + G + 1.0, pins[0], x1 - 1.0, pins[1], 1.0)
    return [(body + left + right, 1)]


@icon('battery')
def battery(x0=2.0, x1=19.0, y0=6.5, y1=17.5, r=3.0, level=11.5):
    # a battery on its side: the case in the one weight, a charge inside it a gap from the case, the cap at the right
    case = holes(rrect(x0, y0, x1, y1, r), rrect(x0 + W, y0 + W, x1 - W, y1 - W, r - W))
    charge = rrect(x0 + W + G, y0 + W + G, level, y1 - W - G, 1.0)
    cap = rrect(x1 + 1.0, 10.0, 22.0, 14.0, 1.0)
    return [(case + charge + cap, 1)]


def line_arrow(x, up, top=3.5, bottom=20.5, arm=4.5):
    # a shaft and a two-stroke head of the one weight, as arrow-right, pointing up or down
    tip, tail = (top, bottom) if up else (bottom, top)
    s = -1 if up else 1
    head = path_fillet([(x - arm, tip - s * arm), (x, tip), (x + arm, tip - s * arm)], ARROW_RB)
    return union(stroke(head, W), bar((x, tail), (x, tip - s * 1.25)))


@icon('network')
def network():
    # the network, in and out: an arrow down and an arrow up side by side
    return [(soft(union(line_arrow(7.0, False), line_arrow(17.0, True))), 1)]


def render(name):
    layers = [(s, o) for s, o in ICONS[name]() if s]
    return svg(layers, 24)


def main():
    only = sys.argv[1:]
    os.makedirs(OUT, exist_ok=True)
    n = 0
    for name in ICONS:
        if only and name not in only:
            continue
        try:
            text = render(name)
        except Exception as e:  # noqa: BLE001
            print('FAILED', name, e)
            continue
        with open(os.path.join(OUT, name + '.svg'), 'w') as fh:
            fh.write(text)
        n += 1
    print('wrote', n, 'icons')


if __name__ == '__main__':
    main()
