#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""oort clean's app icon: the oort family's three discs on the rising diagonal in brand blue on a near-white tile,
with the family's fine film grain, in the macOS icon shape with the system's shadow. The near disc is oort clean's
sign, the pie of the menu bar glyph, kept whole: its lower right quarter stays in place in the lightest tone, set off
by the gap. A soft blue shadow lifts the mark off the tile.

Run from the repository root:
    uv run -q --with numpy --with pillow python icons/app/src/appicon.py

It writes into icons/app:
    layers/ground.svg, layers/discs.svg   the two layers of the large icon, as drawn (grain and lift are added after)
    icon.svg                              both layers stacked in the tile, no grain: the vector source
    small-16.svg, small-32.svg, small-64.svg   the drawings for the small sizes, drawn straight at that size
    icon-1024.png                         the large render: layers, grain, lift, tile, shadow
    AppIcon.icns                          the app's icon: one image per pixel size, 16 to 1024
    MenuIcon.icns                         the menu bar part's icon (its notifications show it): 16 to 128

The SVG is drawn by Chromium's headless shell, offscreen. Install it with
`npx playwright install chromium-headless-shell`; it is found in Playwright's cache, or set CHROME_HEADLESS_SHELL to
its path. Grain, lift, tile outline, shadow and the icns file are done here, in numpy.
"""
import glob
import io
import math
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import zlib

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from grain import _blur, film_grain_rgb  # noqa: E402

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "src"))
import geo  # noqa: E402  icons/src/geo.py, the icon set's geometry

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))     # icons/app

# ---------------------------------------------------------------- the tile
# The macOS icon shape at 1024: body 100 to 924, continuous corners. One eighth of the outline, from the middle of
# the left edge up to the corner's diagonal; the rest is its mirror images. Traced from the system's own icons on
# macOS 27.2 and simplified to within 0.02 px.
CORNER = [(99.941, 511.5), (99.941, 423.5), (99.972, 419.5), (100.03, 386.5), (100.157, 369.5), (100.404, 353.5),
          (100.869, 336.5), (100.983, 334.5), (101.512, 322.5), (102.443, 308.5), (103.66, 295.5), (105.304, 282.5),
          (105.93, 278.5), (106.125, 277.5), (106.914, 272.5), (107.27, 270.5), (108.88, 262.5), (109.716, 258.5),
          (110.004, 257.5), (110.918, 253.5), (111.219, 252.5), (111.916, 249.5), (112.208, 248.5),
          (112.713, 246.5), (113.036, 245.5), (113.874, 242.5), (114.198, 241.5), (115.08, 238.5), (115.91, 235.5),
          (117.581, 231.5), (118.038, 230.5), (118.812, 228.5), (120.09, 225.5), (120.866, 223.5), (121.316, 222.5),
          (122.562, 219.5), (123.556, 217.5), (124.105, 216.5), (124.6, 215.5), (129.305, 206.5), (129.799, 205.5),
          (130.344, 204.5), (130.837, 203.5), (132.17, 201.5), (132.762, 200.5), (134.107, 198.5), (134.698, 197.5),
          (135.342, 196.5), (136.059, 195.5), (136.618, 194.5), (137.258, 193.5), (137.839, 192.5),
          (139.187, 190.5), (139.784, 189.5), (141.281, 187.5), (142.111, 186.5), (142.77, 185.5), (145.162, 182.5),
          (145.82, 181.5), (146.648, 180.5), (148.218, 178.5), (148.862, 177.5), (149.717, 176.5), (150.503, 175.5),
          (151.373, 174.5), (155.131, 170.5), (155.845, 169.5), (158.683, 166.5), (162.399, 162.5)]


def tile_polygon():
    e = np.array(CORNER)
    tl = np.vstack([e, e[::-1][:, ::-1][1:]])           # mirrored on the diagonal: the whole top-left corner

    def rot(p, k):                                      # quarter turns clockwise on screen, about the centre
        q = p - 512
        for _ in range(k):
            q = np.column_stack([-q[:, 1], q[:, 0]])
        return q + 512
    return np.vstack([rot(tl, i)[:-1] for i in range(4)])


TILE_D = "M" + "L".join(f"{x:.3f} {y:.3f}" for x, y in tile_polygon()) + "Z"

# The system's shadow under the tile, as a model: the tile's outline moved 10 px down, blurred (sigma 16 px), at
# 22.6 % black. Fitted to the shadow macOS 27.2 draws under its own icons, within 3.4 of 255 everywhere.
SHADOW_DY, SHADOW_SIGMA, SHADOW_ALPHA = 10, 16.0, 0.2257

# ---------------------------------------------------------------- colour
PAPER = ("#FFFFFF", "#ECEEF3")                           # the tile, top to bottom
# Each part lit from the lower left: (lit tone, shaded tone). Near disc, middle disc, far disc, the slice.
BLUE_ON_PAPER = [("#4B70E2", "#2947B0"), ("#7C98F5", "#4A6FE4"), ("#A9BCF8", "#7C96EA"), ("#C9D5FB", "#A9BCF8")]
BLUE_ON_PAPER_SMALL = [("#3F66DC", "#2F54CC"), ("#6F8DF0", "#5074E2"), ("#9DB1F1", "#8AA4F8"), ("#C9D5FB", "#A9BCF8")]
# The lift: a soft shadow of the mark on the tile, large icon only. Blur and offset in px at 1024.
LIFT = dict(colour="#1B2F86", opacity=.22, blur=9.0, dy=7)

# ---------------------------------------------------------------- the drawing
# The oort mark on its 64 grid: near disc r 15 at (23.1, 39.9), middle r 10 at (35.5, 22.2), far r 6.6 at
# (49.3, 15.8). Each back disc is cut back by `gap` around the whole disc in front of it. oort clean's sign is the
# near disc as a pie: the slice of `cut` degrees around `at` (clockwise from 3 o'clock, so 45 is the lower right) is
# kept in place in the lightest tone, `sgap` away from the rest of the disc. Every tip and every inner corner is
# rounded at `round` (grid units). `s` is px per grid unit at 1024; (dx, dy) moves the mark in px at 1024.
LARGE = dict(s=11.2, gap=3.0, sgap=3.0, round=1.4, dx=0.0, dy=0.0, tones=BLUE_ON_PAPER)
# The small sizes are drawn for their pixel grid: a larger mark, gaps of at least a pixel, and the slice's gap in whole
# pixels with its edges on pixel lines (sgap_px). At 16 px the slice has no gap: a gap under a pixel turned the disc
# to mush, and the slice's own tone carries it.
SMALL = {
    16: dict(s=12.5, gap=5.2, sgap_px=0, round=1.4, tones=BLUE_ON_PAPER_SMALL),
    32: dict(s=12.2, gap=4.4, sgap_px=2, round=1.4, tones=BLUE_ON_PAPER_SMALL),
    64: dict(s=11.8, gap=4.6, sgap_px=3, round=1.4, tones=BLUE_ON_PAPER_SMALL),
}
CUT, AT = 90.0, 45.0
NEAR, NEAR_R = (23.1, 39.9), 15.0
MID, MID_R = (35.5, 22.2), 10.0
FAR, FAR_R = (49.3, 15.8), 6.6


def mix(a, b, t):
    A = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    B = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x + (y - x) * t):02X}" for x, y in zip(A, B))


def lit(i, a, b, box):
    """light from the lower left: a lit tone, b shaded tone, across the disc's box (x0, y0, x1, y1) in px"""
    x0, y0, x1, y1 = box
    return (f'<linearGradient id="{i}" gradientUnits="userSpaceOnUse" x1="{x0:.1f}" y1="{y1:.1f}" x2="{x1:.1f}" '
            f'y2="{y0:.1f}"><stop offset="0" stop-color="{a}"/><stop offset=".5" stop-color="{mix(a, b, .5)}"/>'
            f'<stop offset="1" stop-color="{b}"/></linearGradient>')


def wedge(apex, r):
    """the cut's wedge from apex, reaching past a disc of radius r around it"""
    a0, a1, big = math.radians(AT - CUT / 2), math.radians(AT + CUT / 2), r * 1.6
    return geo.polygon([apex, (apex[0] + big * math.cos(a0), apex[1] + big * math.sin(a0)),
                        (apex[0] + big * math.cos(a1), apex[1] + big * math.sin(a1))])


def parts(gap, sgap, round):
    """the four shapes on the 64 grid, back to front: far, middle, near disc's body, slice"""
    bis = math.radians(AT)
    k = (sgap / 2) / math.sin(math.radians(CUT / 2))          # the wedge moved so its edges are sgap/2 off
    out_apex = (NEAR[0] - k * math.cos(bis), NEAR[1] - k * math.sin(bis))
    in_apex = (NEAR[0] + k * math.cos(bis), NEAR[1] + k * math.sin(bis))
    disc = geo.circle(NEAR, NEAR_R)
    body = geo.diff(disc, wedge(out_apex, NEAR_R))
    piece = geo.inter_(disc, wedge(in_apex, NEAR_R))
    mid = geo.diff(geo.circle(MID, MID_R), geo.circle(NEAR, NEAR_R + gap))
    far = geo.diff(geo.circle(FAR, FAR_R), geo.circle(MID, MID_R + gap))
    # The notch's inner corner is concentric with the slice's corner (radius round + sgap), so the gap between
    # them stays sgap wide around the corner too.
    return [geo.fillet_shape(far, round, round), geo.fillet_shape(mid, round, round),
            geo.fillet_shape(body, round, round + sgap), geo.fillet_shape(piece, round, round)]


def path_d(shape, f, s):
    """geo's SVG path, placed: f maps a grid point to px, s scales a radius"""
    q = lambda p: "%.2f %.2f" % f(p)  # noqa: E731
    out = []
    for contour in shape:
        segs = [x for x in contour if x.length() > 1e-4]
        out.append("M" + q(segs[0].start()))
        for x in segs:
            if isinstance(x, geo.Line):
                out.append("L" + q(x.end()))
            else:
                for a in ([x] if abs(x.sw) < 1.9 * math.pi else [x.sub(0, .5), x.sub(.5, 1)]):
                    out.append("A%.2f %.2f 0 %d %d %s" % (a.r * s, a.r * s, abs(a.sw) > math.pi, a.sw > 0, q(a.end())))
        out.append("Z")
    return "".join(out)


def discs(p, s, gap, sgap, round, tones, dx=0.0, dy=0.0):
    """the mark in the 1024 icon space: (defs, svg)"""
    f = lambda g: (512 + dx + (g[0] - 32) * s, 512 + dy + (g[1] - 32.05) * s)  # noqa: E731

    def box(c, r):
        x, y = f(c)
        return (x - r * s - 2, y - r * s - 2, x + r * s + 2, y + r * s + 2)
    boxes = [box(FAR, FAR_R), box(MID, MID_R), box(NEAR, NEAR_R), box(NEAR, NEAR_R)]
    order = [2, 1, 0, 3]                                     # tones of far, middle, near, slice
    defs = "".join(lit(f"{p}{i}", *tones[order[i]], boxes[i]) for i in range(4))
    svg = "".join(f'<path d="{path_d(x, f, s)}" fill="url(#{p}{i})"/>' for i, x in enumerate(parts(gap, sgap, round)))
    return defs, svg


def ground():
    defs = ('<linearGradient id="paper" gradientUnits="userSpaceOnUse" x1="0" y1="100" x2="0" y2="924">'
            f'<stop offset="0" stop-color="{PAPER[0]}"/><stop offset="1" stop-color="{PAPER[1]}"/></linearGradient>')
    return defs, '<rect width="1024" height="1024" fill="url(#paper)"/>'


# The large icon's grain per layer: radius in output px, chroma (0 one grain layer, 1 three), amount mixed in.
# The tile's grain is a strip `repeat` px wide laid side by side, in steps of `step` of 255: the PNG then stores each
# row's grain once instead of eight times, which halves the icon's bytes. The grain itself is the same fine grain; at
# every size macOS shows, the repeat and the steps did not show beside the grain drawn whole (checked by looking at
# the icon macOS resolves for the bundle, 16 to 512 pt, 1x and 2x, zoomed).
GROUND_GRAIN = dict(radius=.2, chroma=0, amount=.6, seed=11, repeat=128, step=3)
DISCS_GRAIN = dict(radius=.13, chroma=.15, amount=.5, seed=13)


def layers():
    gd, gs = ground()
    dd, ds = discs("L", **LARGE)
    return [dict(name="ground", defs=gd, svg=gs), dict(name="discs", defs=dd, svg=ds)]


def doc(body, defs="", clip=False):
    if clip:
        body = f'<g clip-path="url(#tile)">{body}</g>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
            f'<defs><clipPath id="tile"><path d="{TILE_D}"/></clipPath>{defs}</defs>{body}</svg>\n')


def placed(px):
    """the drawing for px: the slice's gap as whole pixels (sgap_px, 0 for none), its two edges on pixel lines"""
    d = dict(SMALL[px])
    want = d.pop("sgap_px", None)
    if want is not None:
        k = px / 1024                                   # output px per icon px
        d["sgap"] = want / (d["s"] * k)
        for axis, g in ((0, NEAR[0] - 32), (1, NEAR[1] - 32.05)):
            at = (512 + d.get("d" + "xy"[axis], 0.0) + g * d["s"]) * k     # the notch's corner, output px
            to = round(at - want / 2) + want / 2
            d["d" + "xy"[axis]] = d.get("d" + "xy"[axis], 0.0) + (to - at) / k
    return d


def small_doc(px):
    gd, gs = ground()
    dd, ds = discs("S", **placed(px))
    return doc(gs + ds, gd + dd)


# ---------------------------------------------------------------- drawing offscreen
def chrome():
    p = os.environ.get("CHROME_HEADLESS_SHELL")
    if p:
        return p
    found = sorted(glob.glob(os.path.expanduser(
        "~/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell")))
    if not found:
        sys.exit("No Chromium headless shell. Run: npx playwright install chromium-headless-shell, "
                 "or set CHROME_HEADLESS_SHELL")
    return found[-1]


def shot(svg_text, px):
    """the SVG (1024 space) drawn at px by px, RGBA float"""
    win = max(px, 1024)                       # the shell's window has a minimum size: draw in its top left corner
    svg_text = svg_text.replace('width="1024" height="1024">', f'width="{px}" height="{px}">', 1)
    with tempfile.TemporaryDirectory(prefix="oortclean-icon-") as t:
        src, out = pathlib.Path(t, "in.svg"), pathlib.Path(t, "out.png")
        src.write_text(svg_text)
        subprocess.run([chrome(), "--headless", "--disable-gpu", "--hide-scrollbars", "--no-sandbox",
                        "--force-color-profile=srgb", "--default-background-color=00000000",
                        "--force-device-scale-factor=1", f"--window-size={win},{win}",
                        f"--screenshot={out}", f"file://{src}"], check=True, capture_output=True)
        im = Image.open(out).convert("RGBA")
        if im.size != (win, win):
            raise SystemExit(f"headless shell drew {im.size}, wanted {win}")
        return np.asarray(im, dtype=np.float32)[:px, :px] / 255


def at4(svg_text, px):
    """drawn at 4x or more (256 px at least) and averaged down: each pixel is the area its shapes cover"""
    return box(shot(svg_text, px * max(4, 256 // px)), px)


def box(im, px):
    n = im.shape[0] // px
    a = im[..., 3:4]
    pre = np.concatenate([im[..., :3] * a, a], axis=-1).reshape(px, n, px, n, 4).mean(axis=(1, 3))
    out = pre.copy()
    out[..., :3] = np.where(pre[..., 3:4] > 1e-6, pre[..., :3] / np.maximum(pre[..., 3:4], 1e-6), 0)
    return out


_COV = {}


def coverage(px):
    if px not in _COV:
        _COV[px] = at4(doc(f'<path d="{TILE_D}" fill="#fff"/>'), px)[..., 3]
    return _COV[px]


def shadow(px):
    m = np.roll(coverage(1024), SHADOW_DY, axis=0)
    m[:SHADOW_DY] = 0
    s = np.clip(_blur(m, SHADOW_SIGMA) * SHADOW_ALPHA, 0, 1)
    if px != 1024:
        s = s.reshape(px, 1024 // px, px, 1024 // px).mean(axis=(1, 3))
    return s


def over(dst, src):
    a = src[..., 3:4]
    out = np.empty_like(dst)
    out[..., 3:4] = a + dst[..., 3:4] * (1 - a)
    rgb = src[..., :3] * a + dst[..., :3] * dst[..., 3:4] * (1 - a)
    out[..., :3] = np.where(out[..., 3:4] > 1e-6, rgb / np.maximum(out[..., 3:4], 1e-6), 0)
    return out


def grain_layer(im, radius, chroma, seed, amount):
    """film grain on the colour of a layer, inside its own alpha; alpha untouched"""
    ys, xs = np.nonzero(im[..., 3] > 0)
    if not len(ys):
        return im
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    im = im.copy()
    g = film_grain_rgb(im[y0:y1, x0:x1, :3], radius, chroma=chroma, seed=seed)
    im[y0:y1, x0:x1, :3] = im[y0:y1, x0:x1, :3] * (1 - amount) + g * amount
    return im


def tile_grain(im, radius, chroma, seed, amount, repeat, step):
    """grain on the tile, which is the same along every row: a strip `repeat` px wide grained (cut from a wider run, so
    its edges are inside grain like any other), laid side by side, and rounded to steps of `step` of 255"""
    w = repeat + 64
    strip = grain_layer(im[:, :w], radius, chroma, seed, amount)
    d = (strip - im[:, :w])[:, 32:32 + repeat, :3]
    d = np.tile(d, (1, -(-im.shape[1] // repeat), 1))[:, :im.shape[1]]
    out = im.copy()
    out[..., :3] += np.round(d * 255 / step) * step / 255
    return out


def finish(acc, px):
    acc = acc.copy()
    acc[..., 3] *= coverage(px)
    sh = np.zeros_like(acc)
    sh[..., 3] = shadow(px)
    return over(sh, acc)


def lift(d):
    """the mark's soft shadow on the tile, from the discs layer's alpha"""
    a = np.roll(d[..., 3], LIFT["dy"], axis=0)
    a[:LIFT["dy"]] = 0
    out = np.zeros_like(d)
    out[..., :3] = [int(LIFT["colour"][i:i + 2], 16) / 255 for i in (1, 3, 5)]
    out[..., 3] = np.clip(_blur(a, LIFT["blur"]) * LIFT["opacity"], 0, 1)
    return out


def large():
    ground_, discs_ = (shot(doc(L["svg"], L["defs"]), 1024) for L in layers())
    # The tile's gradient runs top to bottom only: each row is one tone. The shell dithers it by a level along the
    # row; the mean takes that out, so every row is the same along its length and its grain can repeat.
    ground_[..., :3] = ground_[..., :3].mean(axis=1, keepdims=True)
    acc = tile_grain(ground_, **GROUND_GRAIN)
    acc = over(acc, lift(discs_))
    acc = over(acc, grain_layer(discs_, **DISCS_GRAIN))
    return finish(acc, 1024)


def small(px):
    return finish(at4(small_doc(px), px), px)


def to_image(im):
    return Image.fromarray((np.clip(im, 0, 1) * 255 + .5).astype(np.uint8), "RGBA")


def png_bytes(img):
    """the smallest of Pillow's PNG and one PNG per row filter (the same pixels; zlib at level 9)"""
    b = io.BytesIO()
    img.save(b, "PNG", optimize=True)
    return min([b.getvalue()] + [png_filtered(np.asarray(img.convert("RGBA")), f) for f in range(5)], key=len)


def png_filtered(a, f):
    """an RGBA PNG whose every row uses filter f: 0 none, 1 sub, 2 up, 3 average, 4 Paeth"""
    a = a.astype(np.int16)
    left, up, ul = np.zeros_like(a), np.zeros_like(a), np.zeros_like(a)
    left[:, 1:], up[1:], ul[1:, 1:] = a[:, :-1], a[:-1], a[:-1, :-1]
    if f == 4:
        p = left + up - ul
        pa, pb, pc = abs(p - left), abs(p - up), abs(p - ul)
        pred = np.where((pa <= pb) & (pa <= pc), left, np.where(pb <= pc, up, ul))
    else:
        pred = [0 * a, left, up, (left + up) // 2][f]
    h, w, _ = a.shape
    rows = ((a - pred) % 256).astype(np.uint8).reshape(h, w * 4)
    raw = np.concatenate([np.full((h, 1), f, np.uint8), rows], axis=1).tobytes()
    z = zlib.compressobj(9, zlib.DEFLATED, 15, 9)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", z.compress(raw) + z.flush()) + chunk(b"IEND", b""))


# One image per pixel size, no size twice. The type names the size the system looks the image up by. 16 px is ic04 in
# the run-length ARGB form iconutil writes (macOS draws a PNG there as noise); 32 px is 16 at 2x and 64 px 32 at 2x
# (PNG); 128 and 256 at 1x; 1024 as 512 at 2x. No 512: macOS scales the 1024 down for it as faithfully as it draws
# the render scaled here (checked with the icon macOS resolves for the built app), and it saves a quarter of a
# megabyte of download.
ICNS_TYPE = {16: b"ic04", 32: b"ic11", 64: b"ic12", 128: b"ic07", 256: b"ic08", 1024: b"ic10"}
APP_SIZES = (16, 32, 64, 128, 256, 1024)
# The menu bar part shows no window and no Dock icon; macOS shows its icon on its notifications and in the settings
# that list them, at 128 px or less.
MENU_SIZES = (16, 32, 64, 128)


def rle(d):
    """the icns run-length code of one channel: n < 128 copies n + 1 bytes, n >= 128 repeats a byte n - 125 times"""
    out, i, n = bytearray(), 0, len(d)

    def run(k):
        j = k
        while j < n and d[j] == d[k] and j - k < 130:
            j += 1
        return j - k
    while i < n:
        r = run(i)
        if r >= 3:
            out += bytes([r + 125, d[i]])
            i += r
        else:
            s = i
            while i < n and i - s < 128 and run(i) < 3:
                i += 1
            out += bytes([i - s - 1]) + d[s:i]
    return bytes(out)


def argb(img):
    a = np.asarray(img.convert("RGBA"))
    return b"ARGB" + b"".join(rle(a[..., c].tobytes()) for c in (3, 0, 1, 2))


def write_icns(path, images):
    body = b"".join(ICNS_TYPE[px] + struct.pack(">I", len(d) + 8) + d for px, d in sorted(images.items()))
    pathlib.Path(path).write_bytes(b"icns" + struct.pack(">I", len(body) + 8) + body)


def main():
    out = os.environ.get("OUTDIR") or APP
    os.makedirs(out + "/layers", exist_ok=True)
    for L in layers():
        pathlib.Path(f"{out}/layers/{L['name']}.svg").write_text(doc(L["svg"], L["defs"]))
    gd, gs = ground()
    dd, ds = discs("L", **LARGE)
    pathlib.Path(f"{out}/icon.svg").write_text(doc(gs + ds, gd + dd, clip=True))
    for px in SMALL:
        pathlib.Path(f"{out}/small-{px}.svg").write_text(small_doc(px))

    big = to_image(large())
    pngs = {1024: png_bytes(big)}
    pathlib.Path(f"{out}/icon-1024.png").write_bytes(pngs[1024])
    for px in (128, 256, 512):
        pngs[px] = png_bytes(big.resize((px, px), Image.LANCZOS))
    for px in SMALL:
        pngs[px] = png_bytes(to_image(small(px)))
    if os.environ.get("ALL_SIZES"):                        # every size as a PNG, to look at
        for px, d in pngs.items():
            pathlib.Path(f"{out}/icon-{px}.png").write_bytes(d)
    entries = dict(pngs)
    entries[16] = argb(Image.open(io.BytesIO(pngs[16])))
    write_icns(f"{out}/AppIcon.icns", {px: entries[px] for px in APP_SIZES})
    write_icns(f"{out}/MenuIcon.icns", {px: entries[px] for px in MENU_SIZES})
    for px in sorted(pngs):
        print(f"{px:5d} px  {len(pngs[px]):8d} bytes")
    print("wrote", out)


if __name__ == "__main__":
    main()
