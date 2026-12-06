#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""The oort icon set, objects half: the 24 grid object and place marks.

Usage: OUTDIR=<folder> python3 icons/src/build.py [name ...]    (no names: every mark this file owns)

Rules (all numbers in grid units, 24 grid):
  W  = 2     the one line weight: every knocked-out line
  G  = 1.5   the passing gap: the layer behind is cut back by this much around the front layer
  T          the one second tone (opacity of the layer behind). Nothing in the drawings depends on its value.
  corners: outer fillet 1, concave fillet 0.75, panels radius 2.75 to 3.5; every tip a cut leaves and every
  arrowhead tip CUT = 1.75 (never under 1.5); a hole's inner corners RT = 1 (the ink tongue they leave is an outer
  corner), so a knocked-out line of weight W bends round KB = 2 at its centre line
  single tone on purpose: cloud; the cloud family, one outline (backed-up, backing-up, streaming: the sign knocked
  out; offline: a slash fused to the cloud's larger part, the rest cut back by the gap); clock (the hands knocked
  out of a coin); film (a play hole); settings (two sliders); restore (one arrow round).

The states, bare glyphs and menu bar glyphs are drawn by glyphs.py and menubar.py, which import from geo.py.
Importing this module has no side effects.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from geo import (TAU, Arc, Line, add, arc_pts, carrier_x, circle, diff, fillet, fillet_shape, inter_, mul,  # noqa: E402
                 path_fillet, polygon, positive, rrect, stroke, svg, union, unit, sub, left, area, reverse)

OUT = os.environ.get('OUTDIR')   # every mark of this file, for a look; the library itself is written by export.py
W = 2.0
G = 1.5
T = 0.45
RO = 1.0   # outer fillet of tips and cut corners
RI = 0.75  # concave fillet
RT = 1.0   # the inner corners of a hole: the tongue of ink they leave is an outer corner
KB = W / 2 + RT   # the centre line bend of a knocked-out line, so its inner edge keeps the tongue at RT
CUT = 1.75  # every tip a cut leaves: blunt (at least 1.5; 1 on an acute tip reads as a point at 16 px)


# ---------------------------------------------------------------- helpers

def snap_short(shape, eps=0.4):
    """Fold a very short straight piece (left where a cut meets just beside a tangent point) into the straight
    piece after or before it, so the fillet sees one clean corner instead of two crowded ones."""
    out = []
    for contour in shape:
        segs = [s for s in contour if s.length() > 1e-6]
        changed = True
        while changed and len(segs) > 3:
            changed = False
            for i, s in enumerate(segs):
                if not isinstance(s, Line) or s.length() >= eps:
                    continue
                nxt, prv = segs[(i + 1) % len(segs)], segs[i - 1]
                if isinstance(nxt, Line):
                    segs[(i + 1) % len(segs)] = Line(s.a, nxt.b)
                elif isinstance(prv, Line):
                    segs[i - 1] = Line(prv.a, s.b)
                else:
                    continue
                del segs[i]
                changed = True
                break
        out.append(segs)
    return out


def _ext_angle(arc, p, forward=True):
    """sweep (radians, >= 0) to carry arc on along its own circle from its end (forward) or back from its start
    to the point p on that circle"""
    a = math.atan2(p[1] - arc.c[1], p[0] - arc.c[0])
    if forward:
        e = arc.a0 + arc.sw
        return (a - e) % TAU if arc.sw > 0 else (e - a) % TAU
    return (arc.a0 - a) % TAU if arc.sw > 0 else (a - arc.a0) % TAU


def carry_arcs(shape, eps=1.6):
    """Where a cut meets a straight piece just past a round corner and leaves a crowded tip, drop the short
    straight piece and carry the round corner on along its own circle to the cut: the tip gets blunter and the
    fillet has room."""
    out = []
    for contour in shape:
        segs = [s for s in contour if s.length() > 1e-6]
        changed = True
        while changed and len(segs) > 3:
            changed = False
            n = len(segs)
            for i, s in enumerate(segs):
                if not isinstance(s, Line) or s.length() >= eps:
                    continue
                prv, nxt = segs[i - 1], segs[(i + 1) % n]
                if isinstance(prv, Arc) and isinstance(nxt, Line):
                    best = None
                    for q in carrier_x(('C', prv.c, prv.r), ('L', nxt.a, nxt.b)):
                        ex = _ext_angle(prv, q, True)
                        if ex < math.pi / 2 and 0 < nxt.param(q) < 1 and (best is None or ex < best[0]):
                            best = (ex, q)
                    if best is None:
                        continue
                    ex, q = best
                    segs[i - 1] = Arc(prv.c, prv.r, prv.a0, prv.sw + (ex if prv.sw > 0 else -ex))
                    segs[(i + 1) % n] = Line(q, nxt.b)
                elif isinstance(nxt, Arc) and isinstance(prv, Line):
                    best = None
                    for q in carrier_x(('C', nxt.c, nxt.r), ('L', prv.a, prv.b)):
                        ex = _ext_angle(nxt, q, False)
                        if ex < math.pi / 2 and 0 < prv.param(q) < 1 and (best is None or ex < best[0]):
                            best = (ex, q)
                    if best is None:
                        continue
                    ex, q = best
                    a0 = nxt.a0 - ex if nxt.sw > 0 else nxt.a0 + ex
                    segs[(i + 1) % n] = Arc(nxt.c, nxt.r, a0, nxt.sw + (ex if nxt.sw > 0 else -ex))
                    segs[i - 1] = Line(prv.a, q)
                else:
                    continue
                del segs[i]
                changed = True
                break
        out.append(segs)
    return out


def soft(shape, ro=RO, ri=RI, **kw):
    shape = snap_short(shape)
    try:
        return fillet_shape(shape, ro, ri, **kw)
    except ValueError:
        return fillet_shape(carry_arcs(shape), ro, ri, **kw)


def bar(p0, p1, w=W):
    return stroke([Line(p0, p1)], w)


def bent(points, rb, w=W):
    return stroke(path_fillet(points, rb), w)


def halo(points, rb, g=G, w=W):
    """the glyph grown by the passing gap, used as a cutter"""
    ww = w + 2 * g
    return stroke(path_fillet(points, max(rb, ww / 2 + 1.0)), ww)


def holes(shape, *hs):
    """shape with knocked-out holes (each hole a positive shape fully inside)."""
    out = list(shape)
    for h in hs:
        for c in h:
            out.append(reverse(c))
    return out


def offset_poly(pts, d):
    """Outward miter offset of a convex polygon (negative d: inward)."""
    pts = [p for p in pts]
    if area([Line(pts[i], pts[(i + 1) % len(pts)]) for i in range(len(pts))]) < 0:
        pts = pts[::-1]
    n = len(pts)
    lines = []
    for i in range(n):
        a, b = pts[i], pts[(i + 1) % n]
        nrm = mul(left(unit(sub(b, a))), -d)  # outward is right of travel for positive contours
        lines.append((add(a, nrm), add(b, nrm)))
    out = []
    for i in range(n):
        (a1, b1), (a2, b2) = lines[i - 1], lines[i]
        r_, s_ = sub(b1, a1), sub(b2, a2)
        cr = r_[0] * s_[1] - r_[1] * s_[0]
        t = ((a2[0] - a1[0]) * s_[1] - (a2[1] - a1[1]) * s_[0]) / cr
        out.append(add(a1, mul(r_, t)))
    return out


def rounded_poly(pts, r, inset=0.0, rmin=1.0):
    """A convex polygon with every corner rounded by r, moved inward by inset (exact: the inset of the rounded
    polygon is the rounded inset polygon with radius r - inset, kept at least rmin)."""
    p = offset_poly(pts, -inset) if inset else pts
    rr = max(rmin, r - inset)
    return soft(polygon(p), rr, rr)


ICONS = {}


def icon(name):
    def deco(f):
        ICONS[name] = f
        return f
    return deco


# ---------------------------------------------------------------- arrow and cut helpers

TIP_R = 2.0    # an arrow's tip and every tip a cut leaves: blunt (at least 1.75; 1 on a right angle reads as a point)
WING_R = 1.5   # an arrow head's wing corners (acute: at least 1.5)


def corner_fillet(contour, corners):
    """fillet a positive contour one corner at a time: corners is a list of (corner point, radius); the radius is
    used whether that corner is convex or concave"""
    c = contour
    for p0, r in corners:
        c = fillet(c, r, r, only=lambda p, p0=p0: (p[0] - p0[0]) ** 2 + (p[1] - p0[1]) ** 2 < 1e-4)
    return c


def blunt_arrow(tip, direction, head_w, head_l, shaft_w=None, tail=None, r_tip=TIP_R, r_wing=WING_R, r_in=RI,
                r_tail=None):
    """a solid arrow as one positive contour: a blunt head (tip r_tip, wings r_wing) on a shaft shaft_w wide that ends
    at tail (a point on the axis) with round corners; with tail None, the head alone"""
    d = unit(direction)
    n = left(d)
    base = sub(tip, mul(d, head_l))
    wl, wr = add(base, mul(n, head_w / 2)), sub(base, mul(n, head_w / 2))
    if tail is None:
        pts, radii = [tip, wl, wr], [r_tip, r_wing, r_wing]
    else:
        h = shaft_w / 2
        sl, sr = add(base, mul(n, h)), sub(base, mul(n, h))
        tl, tr = add(tail, mul(n, h)), sub(tail, mul(n, h))
        rt = h - 0.1 if r_tail is None else r_tail
        pts = [tip, wl, sl, tl, tr, sr, wr]
        radii = [r_tip, r_wing, r_in, rt, rt, r_in, r_wing]
    return [corner_fillet(polygon(pts)[0], list(zip(pts, radii)))]


def half_plane(a, b, side, off=0.0, far=80.0):
    """the half plane on one side of the line a-b (side +1: the side of left(b - a)), its edge moved off that way"""
    d = unit(sub(b, a))
    n = mul(left(d), side)
    o = add(a, mul(n, off))
    p0, p1 = add(o, mul(d, -far)), add(o, mul(d, far))
    return polygon([p0, p1, add(p1, mul(n, far)), add(p0, mul(n, far))])


def side_of(a, b, p):
    d = sub(b, a)
    return 1 if (d[0] * (p[1] - a[1]) - d[1] * (p[0] - a[0])) > 0 else -1


# ---------------------------------------------------------------- places (the sidebar)

def tiles(spec, r=3):
    back, front = [], []
    for (x0, y0, x1, y1), full in spec:
        (front if full else back).extend(rrect(x0, y0, x1, y1, r))
    return [(back, T), (front, 1)]


# Single tone (back_tile False): with the lower tile in the second tone and that tone gone, the icon was a tall panel
# and one tile and read as a flag. Three full-tone panels are heavy, so the box is 16 by 16.5 and the tall panel 5.
def overview_dashboard(x0=4.0, y0=3.75, x1=20.0, y1=20.25, xm=9.0, r=2.5, back_tile=False):
    """a dashboard: one tall panel on the left, two stacked tiles on the right (the lower one the lighter tone when
    back_tile), every panel radius r, the gap G between them"""
    ym = (y0 + y1 - G) / 2
    return tiles([((x0, y0, xm, y1), True), ((xm + G, y0, x1, ym), True), ((xm + G, ym + G, x1, y1), not back_tile)],
                 r)


MARK = [((23.1, 39.9), 15.0), ((35.5, 22.2), 10.0), ((49.3, 15.8), 6.6)]   # the Layers mark, 64 grid: near, mid, far


def overview_mark(h=18.5):
    """the oort mark on the 24 grid, single tone: three discs on the rising diagonal, the near one whole, each other
    one cut back by the gap around the disc in front of it"""
    x0, x1 = MARK[0][0][0] - MARK[0][1], MARK[2][0][0] + MARK[2][1]
    y0, y1 = MARK[2][0][1] - MARK[2][1], MARK[0][0][1] + MARK[0][1]
    y0 = min(y0, MARK[1][0][1] - MARK[1][1])
    s = h / (y1 - y0)
    def P(c): return (12 + (c[0] - (x0 + x1) / 2) * s, 12 + (c[1] - (y0 + y1) / 2) * s)
    (nc, nr), (mc, mr), (fc, fr) = [(P(c), r * s) for c, r in MARK]
    near = circle(nc, nr)
    mid = soft(diff(circle(mc, mr), circle(nc, nr + G)), TIP_R, RI)
    far = soft(diff(circle(fc, fr), circle(mc, mr + G)), TIP_R, RI)
    return [(near + mid + far, 1)]


def overview_eye(w=20.0, h=12.5, iris=4.75, pupil=2.25, cy=12.0):
    """an eye: a lens with blunt corners, the iris a ring knocked out around a full-tone pupil (single tone)"""
    # the lens: two equal arcs through the corners (12 -+ w/2, cy) and the tops (12, cy -+ h/2)
    hw, hh = w / 2, h / 2
    R = (hw * hw + hh * hh) / (2 * hh)
    lens = inter_(circle((12, cy - hh + R), R), circle((12, cy + hh - R), R))
    lens = soft(lens, TIP_R, RI)
    return [(holes(lens, circle((12, cy), iris)) + circle((12, cy), pupil), 1)]


def house_solid(apex=(12.0, 2.5), eave=(3.0, 21.0), eave_y=10.75, fascia=2.5, wall=(5.5, 18.5), base=20.75,
                door=3.75, door_top=13.75, r_apex=2.75):
    # h1: one solid house, single tone: a broad roof whose eaves stand out past the walls and end in a short upright
    # edge (no acute eave tip), the apex rounded wide, a door cut up from the base as a slot with a round top
    x0, x1 = eave
    fy = eave_y + fascia
    pts = [apex, (x1, eave_y), (x1, fy), (wall[1], fy), (wall[1], base), (wall[0], base), (wall[0], fy), (x0, fy),
           (x0, eave_y)]
    radii = [r_apex, 1.5, 1.5, RI, 2.0, 2.0, RI, 1.5, 1.5]
    house = [corner_fillet(polygon(pts)[0], list(zip(pts, radii)))]
    if door:
        slot = bar((apex[0], door_top + door / 2), (apex[0], base + 4), door)
        house = soft(diff(house, slot), 1.5, RI)
    return [(house, 1)]


def house_layers(apex=(12.0, 3.25), span=(4.5, 19.5), eave_y=10.5, roof_w=3.5, bend=2.25, body=(6.25, 17.75),
                 base=20.75, body_r=2.5, door=3.5, door_top=15.0):
    # h2: two full-tone parts: the roof, a broad blunt cap (a thick chevron, its eaves round ends, its apex rounded
    # wide) in front, and the body below it held off by the gap G, its top following the roof
    c = (apex[0], apex[1] + roof_w / 2)       # the roof's centre line apex
    path = [(span[0], eave_y), c, (span[1], eave_y)]
    roof = stroke(path_fillet(path, bend), roof_w)
    cutter = stroke(path_fillet(path, bend), roof_w + 2 * G)
    cutter = union(cutter, polygon([(span[0] - 5, eave_y - 30), (span[1] + 5, eave_y - 30), path[2], c, path[0]]))
    body_s = soft(diff(rrect(body[0], c[1], body[1], base, body_r), cutter), CUT, RI)
    if door:
        body_s = soft(diff(body_s, bar((apex[0], door_top + door / 2), (apex[0], base + 4), door)), 1.5, RI)
    return [(roof + body_s, 1)]


OVERVIEWS = {'h1': house_solid, 'h2': house_layers, 'a': overview_dashboard, 'b': overview_mark, 'c': overview_eye}
OVERVIEW = 'h1'


@icon('overview')
def overview(v=None, **kw):
    return OVERVIEWS[v or OVERVIEW](**kw)


# The cloud: ONE outline for cloud and its four states. A flat base from the round left end to the right bump's foot,
# a large bump left of centre, a smaller right bump. 20 wide (2 to 22), 15.5 tall (4.5 to 20). Single tone: the states
# cut their sign out of it (backed-up's check, the arrow holes of backing-up and streaming) or strike it through
# with a full-tone bar fused to its larger side (offline).
CL_LEFT = ((6.0, 16.0), 4.0)       # the round left end
CL_BIG = ((10.5, 10.5), 6.0)       # the large bump: its top on 4.5
CL_RIGHT = ((16.75, 14.75), 5.25)  # the smaller right bump: 22 on the right
CL_BASE = 20.0
CL_VALLEY = 2.0    # the valley between the two bumps
CL_JOINT = 1.5     # where the left end meets the large bump


def _upper_x(a, b):
    return min(carrier_x(('C', a[0], a[1]), ('C', b[0], b[1])), key=lambda p: p[1])


def cloud_outline():
    (lc, lr), (bc, br), (rc, rr) = CL_LEFT, CL_BIG, CL_RIGHT
    p_rb = _upper_x(CL_BIG, CL_RIGHT)
    p_lb = _upper_x(CL_BIG, CL_LEFT)
    bl, bt = (lc[0], CL_BASE), (rc[0], CL_BASE)
    segs = [Line(bl, bt), arc_pts(rc, rr, bt, p_rb, False), arc_pts(bc, br, p_rb, p_lb, False),
            arc_pts(lc, lr, p_lb, bl, False)]
    return [corner_fillet(positive(segs), [(p_rb, CL_VALLEY), (p_lb, CL_JOINT)])]


# backed-up's check: its vertex, and its two arms at 45 degrees (3.25 and 7.75 long), the largest that keeps 1.5 of
# cloud all round (measured: 1.7) with the centre bend KB
CHECK_AT = (9.75, 17.0)
CHECK = [(-3.25, -3.25), (0.0, 0.0), (5.48, -5.48)]


@icon('backed-up')
def backed_up(at=CHECK_AT, pts=CHECK, rb=KB):
    return [(holes(cloud_outline(), bent([add(at, p) for p in pts], rb)), 1)]


# backing-up and streaming: the whole cloud with a solid arrow shaped hole, up or down. A thin line arrow cut out of
# the cloud was too small to tell up from down at 16 px; a solid hole with a blunt head 8.5 across reads.
CA_HEAD = (13.5, 5.5)   # drawn across and long; the blunt corners leave about 9 by 5 seen
CA_SHAFT = 2.75
CA_LEN = 10.0           # drawn tip to tail; the blunt tip leaves about 9.5 seen
CA_AT = {True: (11.75, 13.0), False: (11.75, 12.75)}   # the centre of the drawn hole, up and down


def cloud_arrow_hole(up, at=None, head=CA_HEAD, shaft=CA_SHAFT, length=CA_LEN, r_wing=1.25, r_tip=TIP_R):
    cx, cy = at or CA_AT[up]
    s = -1 if up else 1
    tip, tail = (cx, cy + s * length / 2), (cx, cy - s * length / 2)
    return blunt_arrow(tip, (0, s), head[0], head[1], shaft, tail, r_tip=r_tip, r_wing=r_wing, r_in=RT)


@icon('backing-up')
def backing_up(**kw):
    return [(holes(cloud_outline(), cloud_arrow_hole(True, **kw)), 1)]


@icon('streaming')
def streaming(**kw):
    return [(holes(cloud_outline(), cloud_arrow_hole(False, **kw)), 1)]


OFF_W = 2.25
# The upper end stands about 3.5 past the cloud, like the lower one: when it reached up to the icon's top over the
# cloud's low right side, the icon read as a leaf on a stalk at 16 px.
OFF_SLASH = {'/': ((17.4, 5.1), (3.25, 21.25)), '\\': ((3.0, 2.75), (20.75, 21.0))}


OFF_CROSS_AT = (11.75, 14.0)    # the cross's centre, on the cloud's body where backed-up has its check
OFF_CROSS = 7.0                 # across, round ends included
OFF_CUT = ((21.5, 4.0), (7.0, 22.5))   # the cut slash's centre line, both ends outside the cloud
OFFLINE = 'x'


@icon('offline')
def offline(v=None, **kw):
    # the whole cloud keeps its outline and its flat base, as backed-up and backing-up do; the sign is cut out of it
    return {'x': offline_cross, 's': offline_cut, 'bar': offline_bar}[v or OFFLINE](**kw)


def offline_cross(at=OFF_CROSS_AT, size=OFF_CROSS, w=W):
    # x: a cross cut out of the cloud's body, two crossing lines w wide with round ends; the tongues of ink between
    # its arms rounded at RT
    h = (size - w) / 2
    cross = soft(union(bar(add(at, (-h, -h)), add(at, (h, h)), w), bar(add(at, (h, -h)), add(at, (-h, h)), w)), RO, RT)
    return [(holes(cloud_outline(), cross), 1)]


def offline_cut(a=OFF_CUT[0], b=OFF_CUT[1], w=OFF_W, tip=CUT):
    # s: one slash cut out of the whole cloud as a negative line w wide from outside its upper right to outside its
    # lower left; no positive bar; every tip the cut leaves blunt
    return [(soft(diff(cloud_outline(), bar(a, b, w)), tip, RI), 1)]


def offline_bar(diag='/', a=None, b=None, w=OFF_W, fuse=RI + 0.25):
    # set aside: a full-tone bar fused with the cloud's bump side read as a hat, a leaf or two pebbles at 16 px
    a = a or OFF_SLASH[diag][0]
    b = b or OFF_SLASH[diag][1]
    cl = cloud_outline()
    side = side_of(a, b, CL_BIG[0])
    keep = inter_(cl, half_plane(a, b, side))
    rest = soft(inter_(cl, half_plane(a, b, -side, w / 2 + G)), TIP_R, RI)
    front = soft(union(keep, bar(a, b, w)), RO, fuse)
    return [(front + rest, 1)]


@icon('restore')
def restore(c=(12.9, 12.0), r=7.25, w=4.25, sweep=250, head_at=-150, head_w=13.0, head_l=7.0, dot=0.0):
    # one full-tone arrow round counterclockwise on screen: from its round tail at the lower left, down, round the
    # right and over the top to a blunt head at the upper left pointing down and left
    a_head = math.radians(head_at)
    a_tail = a_head + math.radians(sweep)
    arc = Arc(c, r, a_tail, a_head - a_tail)
    base, d = arc.end(), arc.tangent(1)
    head = blunt_arrow(add(base, mul(d, head_l)), d, head_w, head_l)
    front = soft(union(head, stroke([arc], w)), RO, RI)
    if dot:
        front = front + circle(c, dot)
    return [(front, 1)]


PIE_R = 8.75


def pie(used_from, used_to, c=(12, 12), r=PIE_R, ro=TIP_R):
    """the used slice full tone from used_from to used_to (degrees, clockwise on screen from 3 o'clock), the rest of
    the disc lighter and cut back from it by the gap; every tip the cuts leave blunt (ro)"""
    a0, a1 = math.radians(used_from), math.radians(used_to)
    span = (a1 - a0) % (2 * math.pi)
    p0 = (c[0] + r * math.cos(a0), c[1] + r * math.sin(a0))
    p1 = (c[0] + r * math.cos(a1), c[1] + r * math.sin(a1))
    front = soft([[Line(c, p0), Arc(c, r, a0, span), Line(p1, c)]], ro, RI)
    f0, f1 = a1, a0 + 2 * math.pi
    fspan = f1 - f0
    mid = f0 + fspan / 2
    apex = add(c, mul((math.cos(mid), math.sin(mid)), G / math.sin(fspan / 2)))
    far = 40
    free = polygon([apex, add(apex, mul((math.cos(f0), math.sin(f0)), far)),
                    add(apex, mul((math.cos(mid), math.sin(mid)), far)),
                    add(apex, mul((math.cos(f1), math.sin(f1)), far))])
    back = soft(inter_(circle(c, r), free), ro, RI)
    return [(back, T), (front, 1)]


@icon('free-space')
def free_space(r=PIE_R):
    # used: two thirds, full tone, from 4 o'clock round to 12; free: the third from 12 to 4 o'clock, lighter
    return pie(30, 270, r=r)


LOW_CUT = 34      # degrees: free-space-low's one narrow cut
LOW_AT = -55      # its middle, clockwise on screen from 3 o'clock (upper right)


@icon('free-space-low')
def free_space_low(r=PIE_R, cut=LOW_CUT, at=LOW_AT, c=(12, 12)):
    # nearly full: the whole disc in full tone with one narrow cut from the centre to the rim, nothing lighter
    a0, a1 = math.radians(at + cut / 2), math.radians(at - cut / 2 + 360)
    p0 = (c[0] + r * math.cos(a0), c[1] + r * math.sin(a0))
    p1 = (c[0] + r * math.cos(a1), c[1] + r * math.sin(a1))
    return [(soft([[Line(c, p0), Arc(c, r, a0, a1 - a0), Line(p1, c)]], TIP_R, RI), 1)]


@icon('settings')
def settings(kr=4.5, tw=3.0, ink=(2.0, 22.0), ys=(7.0, 17.0), kxs=(6.5, 17.5), short_min=0.5):
    # two sliders, single tone: each a track with a round knob clearly larger than the track is wide, set in from
    # the ends; the track runs on both sides of its knob as two pills with round ends, held off the knob by the gap
    parts = []
    for y, kx in zip(ys, kxs):
        parts += circle((kx, y), kr)
        stop = kr + G + tw / 2   # a pill's round end stands the gap off the knob
        for a, b in ((ink[0] + tw / 2, kx - stop), (kx + stop, ink[1] - tw / 2)):
            if b - a >= short_min:
                parts += bar((a, y), (b, y), tw)
            elif b - a > -tw / 2 + 1.0:
                m = (a + b) / 2
                parts += bar((m - 0.01, y), (m + 0.01, y), tw)
    return [(parts, 1)]


# ---------------------------------------------------------------- things

@icon('cloud')
def cloud():
    # one full-tone layer, the same outline as the four state icons
    return [(cloud_outline(), 1)]


SCREEN_BEZEL = 2.0


def screen_parts(x0, y0, x1, y1, r, v='b', bezel=SCREEN_BEZEL):
    """a screen: (behind, front). a: one solid panel. b: a full-tone bezel, the display inside it the lighter tone,
    held off the bezel by the gap. c: the bezel alone, the display open."""
    outer = rrect(x0, y0, x1, y1, r)
    if v == 'a':
        return [], outer
    ri = max(1.0, r - bezel)
    front = holes(outer, rrect(x0 + bezel, y0 + bezel, x1 - bezel, y1 - bezel, ri))
    if v == 'c':
        return [], front
    k = bezel + G
    return rrect(x0 + k, y0 + k, x1 - k, y1 - k, 1.0), front


@icon('mac')
def mac(v='b', top=3.5, sx=(4.25, 19.75), sb=15.25, base=(2, 22), bh=3.25, br=1.5):
    # a laptop: the screen above, the deck below it plainly wider, both full tone; the gap between them is the
    # hinge. The deck carries "laptop" when the second tone is gone.
    back, screen = screen_parts(sx[0], top, sx[1], sb, 2.75, v)
    deck = rrect(base[0], sb + G, base[1], sb + G + bh, br)
    return [(back, T), (screen + deck, 1)]


@icon('desktop')
def desktop(v='b', sx=(2.5, 21.5), top=3.25, sb=15.25, neck=(10.25, 13.75), foot=(6.5, 17.5, 2.5), fused=True,
            bezel=2.5):
    # a monitor on a stand: the same screen as mac, a neck and a foot below it in full tone, fused to the screen
    # (with the neck standing off the screen by the gap, the stand read as a loose T at 16 px). Its bezel is 2.5,
    # a little more than mac's, to keep the list's weight with the wider screen.
    back, screen = screen_parts(sx[0], top, sx[1], sb, 2.75, v, bezel)
    fy1 = 21.25
    stand = union(rrect(neck[0], sb - 1, neck[1], fy1 - 1, 0.75), rrect(foot[0], fy1 - foot[2], foot[1], fy1, 1.125))
    if fused:
        front = soft(union(screen, stand), RO, RI)
    else:
        stand = soft(diff(stand, rrect(sx[0] - 5, sb - 5, sx[1] + 5, sb + G, 0)), RO, RI)
        front = screen + stand
    return [(back, T), (front, 1)]


@icon('drive')
def drive():
    # a drive in a little perspective: the top face behind, lighter; the front face whole, its light knocked out
    front = rrect(2, 11.25, 22, 19.75, 3)
    light = circle((17.25, 15.5), 1.5)
    top = rounded_poly([(5.25, 4.5), (18.75, 4.5), (22, 11.25), (2, 11.25)], 2.5)
    top = soft(diff(top, rrect(2 - G, 11.25 - G, 22 + G, 19.75 + G, 3 + G)), RO, RI)
    return [(top, T), (holes(front, light), 1)]


def tabbed(x0, y0, x1, y1, tab_top, step_x, step_w, r=3.0):
    """a folder's silhouette: a panel from y0 to y1 with a tab on its top left up to tab_top, stepping down from
    step_x over step_w"""
    p = polygon([(x0, tab_top), (step_x, tab_top), (step_x + step_w, y0), (x1, y0), (x1, y1), (x0, y1)])
    lo, hi = step_x - 1, step_x + step_w + 1
    c = fillet(p[0], 1.0, 1.0, only=lambda q: lo < q[0] < hi)
    c = fillet(c, r, r, only=lambda q: not (lo < q[0] < hi))
    return [c]


@icon('folder')
def folder(top=7.0, body=10.0, bottom=20.0, step_x=8.75, step_w=2.0, back_top=5.25):
    # the front is the folder's own silhouette with its tab, full tone; behind it the back panel shows above the
    # front's top edge, right of the tab, in the lighter tone, cut back from the front by the gap
    front = tabbed(2, body, 22, bottom, top, step_x, step_w)
    h = body - top
    ln = math.hypot(step_w, h)
    px, py = step_x + G * h / ln, top - G * step_w / ln   # the tab's step moved out by the gap

    def x_at(y): return px + (y - py) * step_w / h
    cutter = polygon([(-5, -5), (x_at(-5), -5), (x_at(body - G), body - G), (29, body - G), (29, 30), (-5, 30)])
    back = soft(diff(rrect(2, back_top, 22, bottom, 2.75), cutter), CUT)
    return [(back, T), (front, 1)]


FOLD = 4.5
FOLD_CLIP = 1.5


def page_parts(x0=5.5, y0=2, x1=18.5, y1=22, fold=FOLD, clip=FOLD_CLIP):
    # fold 4.5: the notch is 6 of the 13 wide page, so the page alone still reads as a sheet, and the turned corner
    # stays a corner (at 3.5 it shrank to a dot that read as a badge; at 5.5 the page alone read as a boot).
    # The turned corner is a right triangle whose two 45 degree tips are clipped flat, clip across, along the page's
    # edges: no acute tip is left. Rounding the tips by 1.5 instead (fold 5.25) turned the corner into a dot at 16 px.
    fx = x1 - fold
    page = rrect(x0, y0, x1, y1, 2.75)
    beyond = polygon([(fx - 4, y0 - 4), (x1 + 8, y0 - 4), (x1 + 8, y0 + fold + 8)])
    flap_pts = [(fx, y0), (x1, y0 + fold), (fx, y0 + fold)]
    cut = [(fx, y0 + clip), (fx + clip, y0 + clip), (x1 - clip, y0 + fold - clip), (x1 - clip, y0 + fold),
           (fx, y0 + fold)]
    flap = soft(polygon(cut), RO, RI)
    page = diff(page, beyond, polygon(offset_poly(flap_pts, G)))
    return soft(page, RO, RI), flap


@icon('file')
def file():
    page, flap = page_parts()
    return [(flap, T), (page, 1)]


@icon('documents')
def documents():
    page, flap = page_parts()
    lines = [bar((9, 11.75), (15, 11.75)), bar((9, 16), (15, 16))]
    return [(flap, T), (holes(page, *lines), 1)]


@icon('image')
def image():
    # a landscape picture: a full-tone frame, a full-tone sun, a big full-tone hill joined to the frame's bottom
    # edge, and a second hill behind it in the lighter tone, cut back from the near hill, the sun and the frame
    x0, y0, x1, y1, ro = 2, 3.5, 22, 20.5, 3.5
    fw = 2.25
    inner = rrect(x0 + fw, y0 + fw, x1 - fw, y1 - fw, ro - fw)
    frame = holes(rrect(x0, y0, x1, y1, ro), inner)
    near_c, near_r = (7.5, 22.5), 9.0
    far_c, far_r = (17.5, 20.0), 9.25
    sun_c, sun_r = (8.75, 9.25), 2.25
    near = inter_(rrect(x0 + 1, y0 + 1, x1 - 1, y1 - 1, ro - 1), circle(near_c, near_r))
    front = soft(union(frame, near), RO, RI)
    room = rrect(x0 + fw + G, y0 + fw + G, x1 - fw - G, y1 - fw - G, max(1.0, ro - fw - G))
    far = soft(diff(inter_(room, circle(far_c, far_r)), circle(near_c, near_r + G)), CUT, RI)
    return [(far, T), (front + circle(sun_c, sun_r), 1)]


FILM_HOLE = [(9.0, 6.75), (18.0, 12.0), (9.0, 17.25)]   # 9 across, 10.5 tall; centroid on the centre line


@icon('film')
def film():
    # single tone on purpose: the screen full tone with a play-shaped hole, corner radius 1 so it stays a triangle
    # at 16 px 1x. Tried and set aside on the 16 and 18 px 1x renders: a lighter screen behind a full-tone triangle
    # (the grey one of the list) and a lighter triangle inside the hole (the gap left it a thin outline).
    return [(holes(rrect(3, 4.5, 21, 19.5, 3), rounded_poly(FILM_HOLE, 1.0)), 1)]


@icon('calendar')
def calendar():
    # full tone: the page's frame with its binding strip filled and two rings on the strip; the page's face lighter,
    # one date marked in it
    x0, y0, x1, y1, r = 3, 4, 21, 21, 3
    fw, strip_b = 2.25, 9.25
    face = rrect(x0 + fw, strip_b, x1 - fw, y1 - fw, r - fw)
    rings = union(bar((8, 3.25), (8, 5), 2.5), bar((16, 3.25), (16, 5), 2.5))
    front = soft(union(holes(rrect(x0, y0, x1, y1, r), face), rings), RO, RI)
    back = holes(rrect(x0 + fw + G, strip_b + G, x1 - fw - G, y1 - fw - G, 1), rrect(12.5, 12.5, 15.25, 15.25, 1))
    return [(back, T), (front, 1)]


@icon('search')
def search():
    # the magnifier: a full-tone ring and handle, the glass inside the ring lighter
    c, r, rw = (10.25, 10.25), 7.25, 2.75
    d = unit((1, 1))
    ring = holes(circle(c, r), circle(c, r - rw))
    handle = bar(add(c, mul(d, r - 1)), (20.5, 20.5), 3.25)
    front = soft(union(ring, handle), RO, RI)
    glass = circle(c, r - rw - G)
    return [(glass, T), (front, 1)]


@icon('encrypted')
def encrypted():
    body = rrect(4.5, 10, 19.5, 21.5, 3.5)
    key = soft(union(circle((12, 14.75), 1.85), bar((12, 15), (12, 18), W)), RO, RT)
    sh_r, sh_w = 4.25, 2.5
    cy = 7.5
    shackle = stroke([Line((12 - sh_r, 12), (12 - sh_r, cy)), Arc((12, cy), sh_r, math.pi, math.pi),
                      Line((12 + sh_r, cy), (12 + sh_r, 12))], sh_w)
    # one fused full-tone padlock: the shackle runs into the body, so it reads closed with the second tone gone
    lock = soft(union(body, shackle), RO, RI)
    return [(holes(lock, key), 1)]


@icon('key')
def key(br=6.0, ring=3.25):
    # the whole key in full tone, single tone on purpose: a ring bow with a clean hole and a blade with two teeth
    bc = (7.75, 16.25)
    d = unit((1, -1))
    n = left(d)
    w = 3.25
    parts = [circle(bc, br), bar(add(bc, mul(d, br - 1)), add(bc, mul(d, 17.5)), w)]
    for t in (10.0, 15.0):
        q = add(bc, mul(d, t))
        parts.append(bar(q, add(q, mul(n, -3.25)), w))
    full = holes(soft(union(*parts), RO, RI), circle(bc, br - ring))
    return [(full, 1)]


@icon('mail')
def mail(x0=2.5, y0=5.0, x1=21.5, y1=19.0, r=3.0, inset=3.0, apex_y=12.75):
    # single tone on purpose: a full-tone envelope with the flap's V knocked out (weight W) from near the top
    # corners down to the middle. The flap as a lighter part read as a tray at 1x.
    v = [(x0 + inset, y0 + inset), (12, apex_y), (x1 - inset, y0 + inset)]
    return [(holes(rrect(x0, y0, x1, y1, r), bent(v, KB)), 1)]


SHIELD = [(4, 4), (12, 2), (20, 4), (20, 11.5), (12, 22), (4, 11.5)]


def shield(inset=0.0, rmin=1.0):
    """the shield, moved inward by inset: the inset of the rounded shield is the inset polygon rounded by the same
    radii less the inset (kept at least rmin)"""
    pts = offset_poly(SHIELD, -inset) if inset else SHIELD
    radii = [2.25, 10, 2.25, 7.5, 3.5, 7.5]
    s = polygon(pts)[0]
    for p0, r in zip(pts, radii):
        rr = max(rmin, r - inset)
        s = fillet(s, rr, 1, only=lambda p, p0=p0: (p[0] - p0[0]) ** 2 + (p[1] - p0[1]) ** 2 < 0.01)
    return [s]


@icon('privacy')
def privacy():
    # a full-tone shield rim, the shield's face inside it lighter
    rim = 2.5
    front = holes(shield(), shield(rim))
    return [(shield(rim + G, rmin=1.5), T), (front, 1)]


def gear(c, body_r, lobe_r, lobe_at, n, rot=0.0):
    parts = [circle(c, body_r)]
    for i in range(n):
        a = rot + i * 2 * math.pi / n
        parts.append(circle((c[0] + lobe_at * math.cos(a), c[1] + lobe_at * math.sin(a)), lobe_r))
    return union(*parts)


def tooth(c, a, r0, r1, w0, w1):
    """a tooth from radius r0 to r1 along angle a, w0 wide at its root and w1 at its tip"""
    d = (math.cos(a), math.sin(a))
    n = left(d)
    p0, p1 = add(c, mul(d, r0)), add(c, mul(d, r1))
    return polygon([add(p0, mul(n, w0 / 2)), add(p1, mul(n, w1 / 2)), sub(p1, mul(n, w1 / 2)), sub(p0, mul(n, w0 / 2))])


@icon('system')
def system(n=8, body_r=6.75, tip_r=9.75, w0=3.75, w1=3.0, hole_r=3.25, rot=None, ro=1.0, ri=0.75):
    # single tone on purpose: a cog of n square teeth (corners rounded at 1, clear valleys between them) with a
    # clean round hole
    c = (12, 12)
    rot = math.pi / n if rot is None else rot
    parts = [circle(c, body_r)] + [tooth(c, rot + i * TAU / n, body_r - 1.5, tip_r, w0, w1) for i in range(n)]
    cog = soft(union(*parts), ro, ri)
    return [(holes(cog, circle(c, hole_r)), 1)]


@icon('apps')
def apps():
    return tiles([((3.25, 3.25, 10.75, 10.75), True), ((13.25, 3.25, 20.75, 10.75), False),
                  ((3.25, 13.25, 10.75, 20.75), True), ((13.25, 13.25, 20.75, 20.75), True)])


@icon('trash')
def trash():
    # the handle's round lower corners sit inside the lid, so its straight sides meet the lid's top edge in a clean
    # corner (ending at 5.5, its corner began just above that edge and the fillet there shrank to 0.235)
    lid = soft(union(rrect(3, 4.25, 21, 6.75, 1.25), rrect(9, 2, 15, 6.25, 1.5)), RO, RI)
    body = soft(polygon([(4.75, 8.25), (19.25, 8.25), (18, 21.5), (6, 21.5)]), 2.75, 1)
    body = holes(body, bar((10, 11.75), (10, 18)), bar((14, 11.75), (14, 18)))
    # single tone: the lid is a part of the bin, not behind it; without it the bin read as a cup
    return [(lid + body, 1)]


@icon('clock')
def clock():
    # single tone on purpose: a coin with the hands knocked out
    pts = [(12, 6.5), (12, 12), (15.5, 14.25)]
    return [(holes(circle((12, 12), 9.25), bent(pts, KB)), 1)]


@icon('download')
def download(head=(12.0, 6.0), shaft=3.0, tip=(12, 16.25), tail=(12, 2.25), tw=2.75):
    # single tone: the tray is what makes it "download" rather than a bare down arrow. The arrow has a blunt head;
    # the tray is a U of weight tw with round ends (cut square, its tops left acute tips), the arrow standing in it
    # with more than the gap all round.
    a = blunt_arrow(tip, (0, 1), head[0], head[1], shaft, tail)
    h = tw / 2
    tray = stroke(path_fillet([(2.5 + h, 11.25), (2.5 + h, 21.5 - h), (21.5 - h, 21.5 - h), (21.5 - h, 11.25)],
                              3.5 - h), tw)
    return [(tray + a, 1)]


@icon('phone')
def phone(v='b', sx=(6.25, 17.75), top=2.5, bottom=21.5, r=3.25):
    # an iPhone: the same screen as mac and desktop (a full-tone bezel, the
    # display inside it the lighter tone, held off the bezel by the gap), stood upright and alone, no deck, no stand.
    back, screen = screen_parts(sx[0], top, sx[1], bottom, r, v)
    return [(back, T), (screen, 1)]


MUSIC_HEADS = (((6.75, 17.5), 3.5), ((16.75, 15.5), 3.5))   # the two note heads: centre and radius
MUSIC_BEAM = (4.75, 2.25, 3.25)   # the beam's top at the left stem's outer edge and at the right one's, its weight
MUSIC_STEM_IN = 0.25             # a stem's outer edge this far inside its head's edge (a tangent would not union)


@icon('music')
def music(heads=MUSIC_HEADS, beam=MUSIC_BEAM, stem=W, stem_in=MUSIC_STEM_IN):
    # single tone on purpose: two beamed notes, the mark people know for music. Round heads (a tilted oval turns into
    # a lens at 16 px); each stem stands at its head's right edge and runs into the beam, which rises to the right
    # and is thicker than a line so it reads as one bar at 16 px. The stems and the beam are one outline.
    (hl, hr) = heads
    xl1 = hl[0][0] + hl[1] - stem_in
    xr1 = hr[0][0] + hr[1] - stem_in
    xl0, xr0 = xl1 - stem, xr1 - stem
    top_l, top_r, bw = beam

    def top(x):
        return top_l + (top_r - top_l) * (x - xl0) / (xr1 - xl0)
    frame = polygon([(xl0, hl[0][1]), (xl0, top(xl0)), (xr1, top(xr1)), (xr1, hr[0][1]), (xr0, hr[0][1]),
                     (xr0, top(xr0) + bw), (xl1, top(xl1) + bw), (xl1, hl[0][1])])
    # the beam's top right corner is acute (it rises): blunt like every cut tip
    return [(soft(union(frame, circle(*hl), circle(*hr)), CUT, RI), 1)]


def render(name, **kw):
    layers = [(s, o) for s, o in ICONS[name](**kw) if s]
    return svg(layers, 24)


def main():
    only = sys.argv[1:]
    unknown = [n for n in only if n not in ICONS]
    if unknown:
        sys.exit('unknown icon: ' + ', '.join(unknown))
    if not OUT:
        sys.exit('set OUTDIR to write every mark of this file; icons/src/export.py writes the library')
    os.makedirs(OUT, exist_ok=True)
    n = 0
    for name in ICONS:
        if only and name not in only:
            continue
        with open(os.path.join(OUT, name + '.svg'), 'w') as fh:
            fh.write(render(name))
        n += 1
    print('wrote', n, 'icons to', os.path.relpath(OUT))


if __name__ == '__main__':
    main()
