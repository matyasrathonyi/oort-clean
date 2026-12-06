# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""Small 2D geometry kit for the layers icons: contours made of lines and circular arcs,
boolean union / difference by piece classification, circular fillets, stroke outlines, SVG output.
Plain Python 3 standard library."""
import math

TAU = 2 * math.pi
EPS = 1e-7


def add(p, q): return (p[0] + q[0], p[1] + q[1])
def sub(p, q): return (p[0] - q[0], p[1] - q[1])
def mul(p, k): return (p[0] * k, p[1] * k)
def dot(p, q): return p[0] * q[0] + p[1] * q[1]
def cross(p, q): return p[0] * q[1] - p[1] * q[0]
def norm(p): return math.hypot(p[0], p[1])
def unit(p):
    n = norm(p)
    return (p[0] / n, p[1] / n)
def dist(p, q): return norm(sub(p, q))
def left(t): return (-t[1], t[0])


class Line:
    def __init__(self, a, b):
        self.a, self.b = a, b
    def start(self): return self.a
    def end(self): return self.b
    def point(self, t): return add(self.a, mul(sub(self.b, self.a), t))
    def tangent(self, t=0): return unit(sub(self.b, self.a))
    def length(self): return dist(self.a, self.b)
    def reverse(self): return Line(self.b, self.a)
    def split(self, t): return Line(self.a, self.point(t)), Line(self.point(t), self.b)
    def sub(self, t0, t1): return Line(self.point(t0), self.point(t1))
    def offset(self, d):
        n = mul(left(self.tangent()), d)
        return Line(add(self.a, n), add(self.b, n))
    def param(self, p):
        v = sub(self.b, self.a)
        return dot(sub(p, self.a), v) / dot(v, v)
    def foot(self, p):  # projection onto the infinite line
        return self.point(self.param(p))
    def sample(self, n=2): return [self.point(i / n) for i in range(n)]


class Arc:
    def __init__(self, c, r, a0, sw):
        self.c, self.r, self.a0, self.sw = c, r, a0, sw
    def point(self, t):
        a = self.a0 + self.sw * t
        return (self.c[0] + self.r * math.cos(a), self.c[1] + self.r * math.sin(a))
    def start(self): return self.point(0)
    def end(self): return self.point(1)
    def tangent(self, t=0):
        a = self.a0 + self.sw * t
        s = 1 if self.sw > 0 else -1
        return (-math.sin(a) * s, math.cos(a) * s)
    def length(self): return abs(self.sw) * self.r
    def reverse(self): return Arc(self.c, self.r, self.a0 + self.sw, -self.sw)
    def split(self, t): return self.sub(0, t), self.sub(t, 1)
    def sub(self, t0, t1): return Arc(self.c, self.r, self.a0 + self.sw * t0, self.sw * (t1 - t0))
    def offset(self, d):
        s = 1 if self.sw > 0 else -1
        return Arc(self.c, self.r - d * s, self.a0, self.sw)
    def param(self, p):
        ang = math.atan2(p[1] - self.c[1], p[0] - self.c[0])
        if self.sw > 0:
            d = (ang - self.a0) % TAU
        else:
            d = (self.a0 - ang) % TAU
        t = d / abs(self.sw)
        # points just before the start wrap to ~TAU; map them to slightly negative
        if t > 1 and (TAU - d) / abs(self.sw) < 1e-6:
            t = -(TAU - d) / abs(self.sw)
        return t
    def foot(self, p):
        return add(self.c, mul(unit(sub(p, self.c)), self.r))
    def sample(self, n=None):
        n = n or max(4, int(abs(self.sw) / 0.08))
        return [self.point(i / n) for i in range(n)]


def arc_pts(c, r, p0, p1, ccw):
    """Arc around c from p0 to p1; ccw=True means increasing angle."""
    a0 = math.atan2(p0[1] - c[1], p0[0] - c[0])
    a1 = math.atan2(p1[1] - c[1], p1[0] - c[0])
    sw = (a1 - a0) % TAU if ccw else -((a0 - a1) % TAU)
    return Arc(c, r, a0, sw)


# ---------- intersections of carriers (infinite line / full circle) ----------

def _carrier(s):
    return ('L', s.a, s.b) if isinstance(s, Line) else ('C', s.c, s.r)


def carrier_x(c1, c2):
    if c1[0] == 'L' and c2[0] == 'L':
        p, r = c1[1], sub(c1[2], c1[1])
        q, s = c2[1], sub(c2[2], c2[1])
        d = cross(r, s)
        if abs(d) < 1e-12:
            return []
        t = cross(sub(q, p), s) / d
        return [add(p, mul(r, t))]
    if c1[0] == 'C' and c2[0] == 'L':
        c1, c2 = c2, c1
    if c1[0] == 'L' and c2[0] == 'C':
        a, b = c1[1], c1[2]
        c, R = c2[1], c2[2]
        d = unit(sub(b, a))
        f = sub(a, c)
        B = dot(f, d)
        C = dot(f, f) - R * R
        disc = B * B - C
        if disc < -1e-12:
            return []
        disc = math.sqrt(max(0, disc))
        return [add(a, mul(d, -B - disc)), add(a, mul(d, -B + disc))]
    c0, r0 = c1[1], c1[2]
    cc, r1 = c2[1], c2[2]
    D = dist(c0, cc)
    if D < 1e-12 or D > r0 + r1 + 1e-12 or D < abs(r0 - r1) - 1e-12:
        return []
    a = (r0 * r0 - r1 * r1 + D * D) / (2 * D)
    h = math.sqrt(max(0, r0 * r0 - a * a))
    u = unit(sub(cc, c0))
    m = add(c0, mul(u, a))
    v = left(u)
    return [add(m, mul(v, h)), add(m, mul(v, -h))]


def seg_x(s1, s2):
    out = []
    for p in carrier_x(_carrier(s1), _carrier(s2)):
        t1, t2 = s1.param(p), s2.param(p)
        if -1e-9 <= t1 <= 1 + 1e-9 and -1e-9 <= t2 <= 1 + 1e-9:
            out.append((min(1, max(0, t1)), min(1, max(0, t2)), p))
    return out


# ---------- contours and shapes ----------
# A contour is a closed list of segments. A shape is a list of contours. Outer contours have positive
# shoelace area (interior on the left normal (-ty, tx)), holes negative.

def poly(contour):
    pts = []
    for s in contour:
        pts += s.sample()
    return pts


def area(contour):
    p = poly(contour)
    return 0.5 * sum(cross(p[i], p[(i + 1) % len(p)]) for i in range(len(p)))


def reverse(contour):
    return [s.reverse() for s in reversed(contour)]


def positive(contour):
    return contour if area(contour) > 0 else reverse(contour)


def inside(shape, p):
    """even-odd point in shape"""
    c = False
    for contour in shape:
        pts = poly(contour)
        n = len(pts)
        for i in range(n):
            a, b = pts[i], pts[(i + 1) % n]
            if (a[1] > p[1]) != (b[1] > p[1]):
                x = a[0] + (p[1] - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
                if x > p[0]:
                    c = not c
    return c


def _pieces(shape, other):
    """Split every contour of shape at its crossings with other; return list of open pieces (seg lists)."""
    pieces = []
    for contour in shape:
        cuts = []  # per segment sorted params
        anycut = False
        for s in contour:
            ts = []
            for oc in other:
                for o in oc:
                    for t1, _, _ in seg_x(s, o):
                        ts.append(t1)
            ts = sorted(set(round(t, 9) for t in ts))
            cuts.append(ts)
            anycut = anycut or bool(ts)
        if not anycut:
            pieces.append(('closed', list(contour)))
            continue
        # rotate so we start right after a cut
        subs = []  # (seg, ends_at_cut)
        for s, ts in zip(contour, cuts):
            prev = 0.0
            for t in ts:
                if t - prev > 1e-7:
                    subs.append([s.sub(prev, t), True])
                elif subs:
                    subs[-1][1] = True
                else:
                    subs.append([None, True])
                prev = t
            if 1 - prev > 1e-7:
                subs.append([s.sub(prev, 1), False])
            elif subs:
                subs[-1][1] = True
        subs = [x for x in subs if x[0] is not None] if subs[0][0] is None else subs
        # start index: first sub after a cut
        k = next(i for i, x in enumerate(subs) if x[1])
        order = subs[k + 1:] + subs[:k + 1]
        cur = []
        for s, endcut in order:
            if s is not None:
                cur.append(s)
            if endcut and cur:
                pieces.append(('open', cur))
                cur = []
        if cur:
            pieces.append(('open', cur))
    return pieces


def _mid(piece):
    segs = piece
    tot = sum(s.length() for s in segs)
    acc = 0
    for s in segs:
        if acc + s.length() >= tot / 2:
            return s.point((tot / 2 - acc) / s.length())
        acc += s.length()
    return segs[0].point(0.5)


def _chain(pieces):
    out = []
    closed = [p for k, p in pieces if k == 'closed']
    opens = [p for k, p in pieces if k == 'open']
    out += closed
    while opens:
        cur = opens.pop(0)
        guard = 0
        while dist(cur[-1].end(), cur[0].start()) > 1e-5 and guard < 1000:
            guard += 1
            e = cur[-1].end()
            j = min(range(len(opens)), key=lambda i: dist(opens[i][0].start(), e)) if opens else None
            if j is None or dist(opens[j][0].start(), e) > 1e-3:
                raise ValueError('cannot chain pieces at %r' % (e,))
            cur += opens.pop(j)
        out.append(cur)
    return out


def boolean(A, B, op):
    pa = _pieces(A, B)
    pb = _pieces(B, A)
    keep = []
    for k, p in pa:
        ins = inside(B, _mid(p))
        if (op in ('union', 'diff') and not ins) or (op == 'inter' and ins):
            keep.append((k, p))
    for k, p in pb:
        ins = inside(A, _mid(p))
        if op == 'union' and not ins:
            keep.append((k, p))
        elif op == 'diff' and ins:
            keep.append((k, reverse(p)))
        elif op == 'inter' and ins:
            keep.append((k, p))
    return _chain(keep)


def union(*shapes):
    r = shapes[0]
    for s in shapes[1:]:
        r = boolean(r, s, 'union')
    return r


def diff(A, *Bs):
    r = A
    for B in Bs:
        r = boolean(r, B, 'diff')
    return r


# ---------- fillets ----------

def _fillet_corner(s1, s2, r, convex):
    d = r if convex else -r
    o1, o2 = s1.offset(d), s2.offset(d)
    corner = s1.end()
    cands = carrier_x(_carrier(o1), _carrier(o2))
    best = None
    for c in cands:
        try:
            f1, f2 = s1.foot(c), s2.foot(c)
        except ZeroDivisionError:   # an offset arc shrank to its centre: no fillet of this radius here
            continue
        t1, t2 = s1.param(f1), s2.param(f2)
        if not (0 < t1 < 1 + 1e-9 and -1e-9 < t2 < 1):
            continue
        # for arcs the foot can be on the wrong side; check distance
        if abs(dist(f1, c) - r) > 1e-6 or abs(dist(f2, c) - r) > 1e-6:
            continue
        sc = dist(c, corner)
        if best is None or sc < best[0]:
            best = (sc, c, t1, t2, f1, f2)
    if best is None:
        return None
    _, c, t1, t2, f1, f2 = best
    a = s1.sub(0, t1)
    b = s2.sub(t2, 1)
    for ccw in (True, False):
        arc = arc_pts(c, r, f1, f2, ccw)
        if dot(arc.tangent(0), s1.tangent(t1)) > 0.99 and abs(arc.sw) < math.pi:
            return a, arc, b
    return None


def fillet(contour, r_out, r_in=None, min_turn=2.0, only=None):
    """Round every corner of a positive contour. r_out for convex corners, r_in for concave."""
    r_in = r_out if r_in is None else r_in
    segs = merge_arcs(list(contour))
    i = 0
    n_done = 0
    while i < len(segs):
        s1, s2 = segs[i], segs[(i + 1) % len(segs)]
        t1, t2 = s1.tangent(1), s2.tangent(0)
        turn = math.degrees(math.atan2(cross(t1, t2), dot(t1, t2)))
        p = s1.end()
        if abs(turn) > min_turn and (only is None or only(p)):
            convex = turn > 0
            r = r_out if convex else r_in
            res = None
            # a very short piece between two corners: round over it as one corner
            short2 = s2.length() < 1.25
            short1 = s1.length() < 1.25 and not short2
            if len(segs) > 3 and (short1 or short2) and _fillet_corner(s1, s2, r, convex) is None:
                start = i if short2 else i - 1
                segs = segs[start:] + segs[:start] if start >= 0 else segs[-1:] + segs[:-1]
                i = 0
                t1 = segs[0].tangent(1)
                t2 = segs[1].tangent(0)
                turn = math.degrees(math.atan2(cross(t1, t2), dot(t1, t2)))
                s1, s2, s3 = segs[i], segs[i + 1], segs[i + 2]
                t3 = s3.tangent(0)
                turn2 = turn + math.degrees(math.atan2(cross(s2.tangent(1), t3), dot(s2.tangent(1), t3)))
                cv = turn2 > 0
                rr = r_out if cv else r_in
                if abs(turn2) > min_turn:
                    res3 = _fillet_corner(s1, s3, rr, cv)
                    if res3 is not None:
                        segs[i:i + 3] = list(res3)
                        i += 2
                        n_done += 1
                        continue
            while r > 0.05 and res is None:
                res = _fillet_corner(s1, s2, r, convex)
                if res is None:
                    r *= 0.9
            if res is None:
                raise ValueError('fillet failed at %r' % (p,))
            a, arc, b = res
            j = (i + 1) % len(segs)
            if j == 0:
                segs[i] = a
                segs[0] = b
                segs.insert(i + 1, arc)
            else:
                segs[i:i + 2] = [a, arc, b]
            i += 2
        else:
            i += 1
        n_done += 1
        if n_done > 2000:
            break
    return [s for s in segs if s.length() > 1e-6]


def merge_arcs(segs):
    """join consecutive arcs of the same circle and lines on the same carrier"""
    out = []
    for s in segs:
        if out:
            p = out[-1]
            if isinstance(p, Arc) and isinstance(s, Arc) and dist(p.c, s.c) < 1e-6 and abs(p.r - s.r) < 1e-6 \
                    and (p.sw > 0) == (s.sw > 0) and abs(p.sw + s.sw) < TAU - 1e-6:
                out[-1] = Arc(p.c, p.r, p.a0, p.sw + s.sw)
                continue
            if isinstance(p, Line) and isinstance(s, Line) and abs(cross(p.tangent(), s.tangent())) < 1e-9 \
                    and dot(p.tangent(), s.tangent()) > 0:
                out[-1] = Line(p.a, s.b)
                continue
        out.append(s)
    if len(out) > 2:
        p, s = out[-1], out[0]
        if isinstance(p, Arc) and isinstance(s, Arc) and dist(p.c, s.c) < 1e-6 and abs(p.r - s.r) < 1e-6 \
                and (p.sw > 0) == (s.sw > 0) and abs(p.sw + s.sw) < TAU - 1e-6:
            out[0] = Arc(p.c, p.r, p.a0, p.sw + s.sw)
            out.pop()
    return out


def fillet_shape(shape, r_out, r_in=None, **kw):
    return [fillet(c, r_out, r_in, **kw) if area(c) > 0 else reverse(fillet(reverse(c), r_in if r_in else r_out, r_out, **kw))
            for c in shape]


# ---------- primitives (all return a shape: list of positive contours) ----------

def circle(c, r):
    return [[Arc(c, r, 0, math.pi), Arc(c, r, math.pi, math.pi)]]


def rrect(x0, y0, x1, y1, r):
    r = min(r, (x1 - x0) / 2, (y1 - y0) / 2)
    segs = []
    pts = [((x1 - r, y1 - r), 0), ((x0 + r, y1 - r), math.pi / 2), ((x0 + r, y0 + r), math.pi), ((x1 - r, y0 + r), 1.5 * math.pi)]
    for c, a in pts:
        arc = Arc(c, r, a, math.pi / 2)
        if segs:
            segs.append(Line(segs[-1].end(), arc.start()))
        segs.append(arc)
    segs.append(Line(segs[-1].end(), segs[0].start()))
    segs = [s for s in segs if s.length() > 1e-9]
    return [positive(segs)]


def polygon(pts):
    n = len(pts)
    return [positive([Line(pts[i], pts[(i + 1) % n]) for i in range(n)])]


def path_fillet(points, rb):
    """Open centre line through points with every bend drawn as an arc of radius rb (list or float)."""
    n = len(points)
    rbs = rb if isinstance(rb, (list, tuple)) else [rb] * n
    segs = []
    cur = points[0]
    for i in range(1, n - 1):
        p0, p1, p2 = points[i - 1], points[i], points[i + 1]
        u = unit(sub(p1, p0))
        v = unit(sub(p2, p1))
        phi = math.atan2(cross(u, v), dot(u, v))
        L = rbs[i] * math.tan(abs(phi) / 2)
        T1 = sub(p1, mul(u, L))
        T2 = add(p1, mul(v, L))
        nrm = left(u) if phi > 0 else mul(left(u), -1)
        c = add(T1, mul(nrm, rbs[i]))
        segs.append(Line(cur, T1))
        segs.append(arc_pts(c, rbs[i], T1, T2, phi > 0))
        cur = T2
    segs.append(Line(cur, points[-1]))
    return [s for s in segs if s.length() > 1e-9]


def stroke(centre, w):
    """Outline of a round-capped stroke along a G1 centre line (lines and tangent arcs)."""
    h = w / 2
    lefts = [s.offset(h) for s in centre]
    rights = [s.offset(-h) for s in reversed(centre)]
    rights = [s.reverse() for s in rights]
    e = centre[-1]
    te = e.tangent(1)
    cap_e = arc_pts(e.end(), h, lefts[-1].end(), rights[0].start(), False)
    # choose cap direction that bulges forward
    if dot(sub(cap_e.point(0.5), e.end()), te) < 0:
        cap_e = arc_pts(e.end(), h, lefts[-1].end(), rights[0].start(), True)
    s0 = centre[0]
    ts = s0.tangent(0)
    cap_s = arc_pts(s0.start(), h, rights[-1].end(), lefts[0].start(), False)
    if dot(sub(cap_s.point(0.5), s0.start()), ts) > 0:
        cap_s = arc_pts(s0.start(), h, rights[-1].end(), lefts[0].start(), True)
    segs = lefts + [cap_e] + rights + [cap_s]
    return [positive(segs)]


def ring_arc(c, r, a0, sw, w):
    return stroke([Arc(c, r, a0, sw)], w)


# ---------- svg output ----------

def fmt(v):
    s = ('%.3f' % v).rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s


def pt(p): return '%s %s' % (fmt(p[0]), fmt(p[1]))


def path_d(shape):
    out = []
    for contour in shape:
        segs = [s for s in contour if s.length() > 1e-4]
        out.append('M' + pt(segs[0].start()))
        for s in segs:
            if isinstance(s, Line):
                out.append('L' + pt(s.end()))
            else:
                parts = [s] if abs(s.sw) < 1.9 * math.pi else [s.sub(0, 0.5), s.sub(0.5, 1)]
                for q in parts:
                    out.append('A%s %s 0 %d %d %s' % (fmt(q.r), fmt(q.r), 1 if abs(q.sw) > math.pi else 0,
                                                     1 if q.sw > 0 else 0, pt(q.end())))
        out.append('Z')
    return ''.join(out)


def svg(layers, size=24):
    """layers: list of (shape, opacity) back to front."""
    lines = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" fill="none">' % (size, size)]
    for shape, op in layers:
        o = '' if op >= 1 else ' opacity="%s"' % fmt(op)
        lines.append('  <path d="%s" fill="currentColor"%s/>' % (path_d(shape), o))
    lines.append('</svg>')
    return '\n'.join(lines) + '\n'


def inter_(A, B):
    return boolean(A, B, 'inter')
