# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""Film grain emulator.

Not noise laid over a picture: the picture is rebuilt out of grains, the way film does it.
Model (the Boolean model used for physically based film grain, see Newson, Delon, Galerne 2017,
"A Stochastic Film Grain Model for Resolution-Independent Rendering"):

- Grains are small opaque discs with random centers (a Poisson process) and random radii (log-normal).
- Where the picture has tone u (0..1), the grain density is chosen so that the fraction of area covered
  by grains is exactly u:  density = -ln(1 - u) / (pi * E[r^2]).
- The grains are drawn at several times the output resolution and then averaged down through a small
  blur, like light passing through the film onto a sensor.

So the tone survives on average, the grain is strongest in the mid tones and calms down in very light
and very dark areas, and grains clump and overlap as they do on film.
"""
import numpy as np


def _blur(a, sigma):
    if sigma <= 0:
        return a
    n = max(1, int(np.ceil(sigma * 3)))
    k = np.exp(-0.5 * (np.arange(-n, n + 1) / sigma) ** 2)
    k /= k.sum()
    for axis in (0, 1):
        pad = [(0, 0)] * a.ndim
        pad[axis] = (n, n)
        p = np.pad(a, pad, mode="reflect")
        out = np.zeros_like(a)
        for i, w in enumerate(k):
            sl = [slice(None)] * a.ndim
            sl[axis] = slice(i, i + a.shape[axis])
            out += w * p[tuple(sl)]
        a = out
    return a


def _stencil_area(rv):
    k = int(np.ceil(rv))
    d = np.arange(-k, k + 1)
    return int((d[:, None] ** 2 + d[None, :] ** 2 <= rv * rv).sum())


def _radii(rng, n, radius, spread, ss):
    sg = np.sqrt(np.log(1 + spread ** 2))
    r = np.exp(np.log(radius) - sg ** 2 / 2 + sg * rng.standard_normal(n))
    r = np.clip(r, radius * 0.3, radius * 3.0) * ss
    return np.maximum(np.round(r * 2) / 2, 1.0)


def film_grain(u, radius=0.33, spread=0.4, ss=None, blur=0.85, seed=0):
    """u: 2D float array of tone 0..1. radius: mean grain radius in output pixels (grains are smaller
    than a pixel, as on film; what you see is their clumping). spread: relative variation of grain size.
    blur: how soft the "scan" is, in output pixels. Returns the grainy tone, same shape."""
    rng = np.random.default_rng(seed)
    if ss is None:
        ss = int(min(8, max(4, np.ceil(1.6 / radius))))
    m = int(np.ceil(radius * 4 + blur * 3)) + 2
    u = np.pad(np.clip(u.astype(np.float32), 0.0, 0.985), m, mode="reflect")
    H, W = u.shape
    # mean grain area as it will really be drawn on the fine grid, so the tone stays exact
    probe = _radii(np.random.default_rng(12345), 20000, radius, spread, ss)
    vals, counts = np.unique(probe, return_counts=True)
    area = sum(_stencil_area(v) * c for v, c in zip(vals, counts)) / counts.sum() / ss ** 2
    n = rng.poisson(-np.log1p(-u) / area)
    ys, xs = np.nonzero(n)
    rep = n[ys, xs]
    cy = (np.repeat(ys, rep) + rng.random(rep.sum())) * ss
    cx = (np.repeat(xs, rep) + rng.random(rep.sum())) * ss
    rq = _radii(rng, cy.size, radius, spread, ss)
    P = int(np.ceil(rq.max())) + 2 if rq.size else 2
    canvas = np.zeros((H * ss + 2 * P, W * ss + 2 * P), dtype=bool)
    iy = np.round(cy).astype(np.int64) + P
    ix = np.round(cx).astype(np.int64) + P
    for rv in np.unique(rq):
        sel = rq == rv
        yy, xx = iy[sel], ix[sel]
        k = int(np.ceil(rv))
        for dy in range(-k, k + 1):
            for dx in range(-k, k + 1):
                if dx * dx + dy * dy <= rv * rv:
                    canvas[yy + dy, xx + dx] = True
    v = canvas[P:P + H * ss, P:P + W * ss].reshape(H, ss, W, ss).mean(axis=(1, 3), dtype=np.float32)
    v = _blur(v, blur)
    return v[m:-m, m:-m]


def film_grain_rgb(rgb, radius=0.33, spread=0.4, chroma=0.15, ss=None, blur=0.85, seed=0):
    """rgb: HxWx3 float 0..1. chroma 0 = one grain layer (black and white film behaviour, tinted);
    chroma 1 = three independent layers like colour film."""
    rgb = np.clip(rgb.astype(np.float32), 0, 1)
    y = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    gy = film_grain(y, radius, spread, ss, blur, seed)
    mono = np.clip(rgb * (gy / np.maximum(y, 1e-3))[..., None], 0, 1)
    if chroma <= 0:
        return mono
    per = np.stack([film_grain(rgb[..., c], radius, spread, ss, blur, seed + 1 + c) for c in range(3)], axis=-1)
    return np.clip((1 - chroma) * mono + chroma * per, 0, 1)


if __name__ == "__main__":
    import sys
    from PIL import Image
    src, dst = sys.argv[1], sys.argv[2]
    rad = float(sys.argv[3]) if len(sys.argv) > 3 else 0.33
    im = np.asarray(Image.open(src).convert("RGB"), dtype=np.float32) / 255
    Image.fromarray((film_grain_rgb(im, rad) * 255 + 0.5).astype(np.uint8)).save(dst)
