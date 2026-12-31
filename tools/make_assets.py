#!/usr/bin/env python3
"""Renders the static artwork used by DDUDash.qml (needs numpy + pillow).

    python3 tools/make_assets.py

Geometry here must match the constants at the top of the display section of
DDUDash.qml: dial centre 400,246 / fuel centre 156,364.
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets")
SS = 4                                   # supersampling
W, H = 800, 480
CX, CY = 400, 246
SANS = "/usr/share/fonts/truetype/liberation/LiberationSans-%s.ttf"


def grid(w, h):
    y, x = np.mgrid[0:h * SS, 0:w * SS]
    return (x + .5) / SS, (y + .5) / SS


def ramp(r, stops):
    """Piecewise-linear RGBA over r. stops = [(r, (R,G,B,A)), ...]"""
    xs = [s[0] for s in stops]
    return np.stack([np.interp(r, xs, [s[1][i] for s in stops]) for i in range(4)], -1)


def over(dst, src):
    a = src[..., 3:4] / 255.
    dst[..., :3] = src[..., :3] * a + dst[..., :3] * (1 - a)
    dst[..., 3:4] = 255 * (a + dst[..., 3:4] / 255. * (1 - a))


def save(arr, name):
    # premultiply before the downsample so transparent edges don't go dark
    a = arr[..., 3:4] / 255.
    h, w = arr.shape[0] // SS, arr.shape[1] // SS
    p = np.concatenate([arr[..., :3] * a, arr[..., 3:4]], -1)
    p = p.reshape(h, SS, w, SS, 4).mean((1, 3))
    a = np.maximum(p[..., 3:4], 1e-6) / 255.
    p[..., :3] = np.where(p[..., 3:4] > 0, p[..., :3] / a, 0)
    Image.fromarray(np.clip(p + .5, 0, 255).astype("uint8"), "RGBA").save(os.path.join(OUT, name), optimize=True)


def layer(w, h, draw, blur=0):
    im = Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))
    draw(ImageDraw.Draw(im))
    if blur:
        rgb = np.asarray(im).astype(float)
        a = np.asarray(im.getchannel("A").filter(ImageFilter.GaussianBlur(blur * SS))).astype(float)
        col = rgb[rgb[..., 3] > 0][0][:3] if (rgb[..., 3] > 0).any() else (0, 0, 0)
        out = np.empty_like(rgb); out[..., :3] = col; out[..., 3] = a
        return out
    return np.asarray(im).astype(float)


def pts(*p):
    return [(x * SS, y * SS) for x, y in p]


def brand(d, x, y, size, right=False):
    """Armature roundel + word mark; y is the vertical centre."""
    f = ImageFont.truetype(SANS % "Bold", int(size * SS))
    b = d.textbbox((0, 0), "BOSCH", font=f)
    r = size * .56
    tw = (b[2] - b[0]) / SS
    if right:
        x = x - tw - size * .5 - 2 * r
    col, cx = (226, 230, 234, 255), x + r
    lw = max(1, int(size * .075 * SS))
    d.ellipse([(cx - r) * SS, (y - r) * SS, (cx + r) * SS, (y + r) * SS], outline=col, width=lw)
    i = r * .66
    d.arc([(cx - i) * SS, (y - i) * SS, (cx + i) * SS, (y + i) * SS], 125, 235, fill=col, width=lw)
    d.arc([(cx - i) * SS, (y - i) * SS, (cx + i) * SS, (y + i) * SS], -55, 55, fill=col, width=lw)
    for s in (-1, 1):
        d.line(pts((cx + s * i * .5, y - i * .8), (cx + s * i * .5, y + i * .8)), fill=col, width=lw)
    d.line(pts((cx - i * .5, y), (cx + i * .5, y)), fill=col, width=lw)
    d.text(((cx + r + size * .5) * SS - b[0], y * SS - (b[1] + b[3]) / 2), "BOSCH", font=f, fill=col)
    return 2 * r + size * .5 + tw


def face():
    x, y = grid(W, H)
    img = np.zeros((H * SS, W * SS, 4)); img[..., 3] = 255
    r = np.hypot(x - CX, y - CY)
    HOR = 283

    # blue haze rising from the horizon line
    k = np.clip((HOR - y) / 150, 0, 1)
    haze = np.where(y < HOR, (1 - k) ** 1.6, 0) * np.clip((x - 48) / 90, 0, 1) * np.clip((752 - x) / 90, 0, 1)
    haze = haze * (.45 + .55 * np.exp(-((x - CX) / 210) ** 2))
    over(img, np.dstack([np.full_like(x, 14), np.full_like(x, 44), np.full_like(x, 78), haze * 150]))

    # highlighted top row of the right panel
    b = np.where((y > 114) & (y < 152) & (x < 752), np.clip((x - 580) / 110, 0, 1), 0) * (.55 + .45 * np.clip((y - 114) / 38, 0, 1))
    over(img, np.dstack([np.full_like(x, 13), np.full_like(x, 66), np.full_like(x, 98), b * 235]))

    # dial: tick band, dark bezel ring, hub
    dial = ramp(r, [(0, (46, 72, 104, 255)), (72, (42, 66, 96, 255)), (86, (28, 44, 64, 255)),
                    (92, (20, 25, 32, 255)), (102, (27, 29, 33, 255)), (112, (20, 21, 24, 255)),
                    (127, (34, 36, 40, 255)), (129, (46, 50, 55, 255)), (139, (34, 39, 45, 255)),
                    (139.6, (34, 39, 45, 0))])
    low = np.clip((y - HOR) / 6, 0, 1)                      # below the horizon the hub drops to near black
    shade = np.where(r < 92, 1 - .82 * low, 1 - .25 * low)
    top = np.where(r < 88, .42 + .58 * np.clip((y - (CY - 88)) / 110, 0, 1), 1)
    dial[..., :3] *= (shade * top)[..., None]
    ang = np.degrees(np.arctan2(y - CY, x - CX)) % 360
    gap = (ang > 56) & (ang < 124)
    dial[..., 3] = np.where(gap & (y > HOR), 0, dial[..., 3])
    over(img, dial)

    def ring(rad, w, c, a, m=1):
        over(img, np.dstack([np.full_like(x, v) for v in c] + [np.clip(w / 2 + .5 - np.abs(r - rad), 0, 1) * a * m]))
    ring(147, 1.1, (52, 74, 100), 190)
    ring(73, 1, (80, 104, 134), 90)
    ring(134.5, 1.3, (125, 132, 140), 170, ~gap)

    # horizon line with centre flare
    for w, a in ((9, 55), (3.5, 90), (.9, 230)):
        g = np.exp(-((y - HOR) / w) ** 2) * np.clip((x - 48) / 60, 0, 1) * np.clip((752 - x) / 60, 0, 1)
        g = g * np.where(y > HOR + 1.2, .35, 1)
        over(img, np.dstack([np.full_like(x, 34), np.full_like(x, 132), np.full_like(x, 182), g * a]))
    fl = np.exp(-((x - CX) / 60) ** 2) * np.where(y < HOR, np.exp(-((HOR - y) / 9)), 0)
    over(img, np.dstack([np.full_like(x, 110), np.full_like(x, 190), np.full_like(x, 235), fl * 170]))
    over(img, np.dstack([np.zeros_like(x)] * 3 + [np.where((y > HOR + 1) & (y < HOR + 3) & (r < 139), 220, 0)]))

    # gear runway
    half = 26 + (y - HOR - 3) * .60
    inside = (y > HOR + 3) & (y < 442) & (np.abs(x - CX) < half)
    e = np.clip((half - np.abs(x - CX)) / np.maximum(half, 1), 0, 1)     # 0 at the edge
    t = np.clip((y - HOR) / 160, 0, 1)
    edge = (1 - e) ** 1.5
    glow = np.maximum(edge, (1 - t * 2.6).clip(0, 1))
    run = np.dstack([glow * 2, glow * 74, glow * 104, np.where(inside, 255, 0)])
    over(img, run)
    m = np.where((y > HOR + 3) & (y < 442), np.clip(1.4 - np.abs(np.abs(x - CX) - half - 1), 0, 1), 0)
    over(img, np.dstack([np.zeros_like(x)] * 3 + [m * 255]))
    ring(147, 1.1, (52, 74, 100), 150, y > 380)

    # fuel gauge track
    fr = np.hypot(x - 156, y - 364)
    over(img, ramp(fr, [(34, (6, 7, 8, 0)), (35, (10, 11, 12, 255)), (43, (24, 25, 27, 255)),
                        (50, (46, 47, 50, 255)), (52, (56, 57, 60, 255)), (52.7, (56, 57, 60, 0))]))

    # panel headers: glowing rule with an angled lead towards the dial
    L = [(48, 93), (247, 95), (285, 64)]
    R = [(752, 93), (553, 95), (515, 64)]
    for P in (L, R):
        rule = lambda d, w, c: d.line(pts(*P[:2]), fill=c, width=int(w * SS))
        over(img, layer(W, H, lambda d: rule(d, 3, (30, 160, 215, 255)), 3.2))
        over(img, layer(W, H, lambda d: rule(d, 1.4, (150, 205, 228, 255))))
        n = 24
        for i in range(n):
            a = [P[1][j] + (P[2][j] - P[1][j]) * i / n for j in (0, 1)]
            c = [P[1][j] + (P[2][j] - P[1][j]) * (i + 1) / n for j in (0, 1)]
            over_l = (110, 125, 138, int(230 * (1 - i / n)))
            sx = slice(int(min(a[0], c[0]) - 3) * SS, int(max(a[0], c[0]) + 3) * SS)
            sy = slice(int(min(a[1], c[1]) - 3) * SS, int(max(a[1], c[1]) + 3) * SS)
            lay = layer(W, H, lambda d: d.line(pts(a, c), fill=over_l, width=int(1.2 * SS)))[sy, sx]
            over(img[sy, sx], lay)

    # right panel rules
    for yy, x0, c, a in ((152, 585, (40, 150, 200), 230), (190, 640, (120, 130, 140), 130), (230, 640, (120, 130, 140), 130)):
        g = np.where(np.abs(y - yy) < .6, 1, 0) * np.clip((x - x0) / 50, 0, 1) * np.clip((752 - x) / (1 if yy == 152 else 30), 0, 1)
        over(img, np.dstack([np.full_like(x, v) for v in c] + [g * a]))

    # bezel lettering
    f = ImageFont.truetype(SANS % "Regular", 15 * SS)
    over(img, layer(W, H, lambda d: d.text((48 * SS, 459 * SS), "Motorsport", font=f, fill=(205, 210, 215, 255), anchor="lm")))
    over(img, layer(W, H, lambda d: brand(d, 752, 459, 17, right=True)))
    save(img, "ddu_face.png")


def half_ring(name, R, stops, size):
    """Ring sector covering -4..180 deg; the QML rotates it under a clip."""
    x, y = grid(size, size); c = size / 2
    r = np.hypot(x - c, y - c)
    ang = (np.degrees(np.arctan2(y - c, x - c)) + 4) % 360
    a = ramp(r, stops)
    a[..., 3] *= ang <= 184
    save(a, name)


def needle(name, w, h):
    x, y = grid(w, h)
    t = x / w                                     # tail (inner) -> tip
    core = np.clip(1.1 - np.abs(y - h / 2), 0, 1)
    a = np.maximum(core, .35 * np.exp(-((y - h / 2) / 2.2) ** 2)) * t ** 1.4 * 255
    save(np.dstack([np.full_like(x, 235), np.full_like(x, 247), np.full_like(x, 255), a]), name)


def led():
    # white core/colour-neutral glow: one per colour, 44x28 with a 22x8 lamp
    for n, c in (("green", (40, 245, 20)), ("yellow", (255, 214, 0)), ("red", (255, 30, 30)), ("blue", (0, 150, 255))):
        box = [11 * SS, 10 * SS, 33 * SS - 1, 18 * SS - 1]
        img = np.zeros((28 * SS, 44 * SS, 4))
        img = layer(44, 28, lambda d: d.rounded_rectangle(box, SS, fill=c + (255,)), 4)
        img[..., 3] = np.clip(img[..., 3] * 1.1, 0, 255)
        core = tuple(int(v + (255 - v) * .22) for v in c)
        over(img, layer(44, 28, lambda d: d.rounded_rectangle(box, SS, fill=core + (255,))))
        save(img, "ddu_led_%s.png" % n)


def thermometer():
    def d_(d):
        w = (240, 244, 248, 255)
        d.rounded_rectangle([7 * SS, 1 * SS, 10 * SS, 17 * SS], int(1.5 * SS), fill=w)
        d.ellipse([4.8 * SS, 14.5 * SS, 12.2 * SS, 21.9 * SS], fill=w)
        d.ellipse([7.1 * SS, 16.8 * SS, 9.9 * SS, 19.6 * SS], fill=(0, 0, 0, 255))
        for i, l in enumerate((5, 4, 5)):
            d.rectangle([12.5 * SS, (3 + 4 * i) * SS, (12.5 + l) * SS, (4.6 + 4 * i) * SS], fill=w)
    save(layer(20, 23, d_), "ddu_thermo.png")


def oil_can():
    # white version of the existing telltale, so both cans share one shape
    im = Image.open(os.path.join(OUT, "oil_pressure_warning.png")).convert("RGBA")
    a = im.getchannel("A")
    im = Image.merge("RGBA", [Image.new("L", im.size, v) for v in (240, 244, 248)] + [a])
    im = im.crop(a.getbbox())
    im.resize((30, round(30 * im.height / im.width)), Image.LANCZOS).save(os.path.join(OUT, "ddu_oil.png"), optimize=True)


def splash():
    probe = brand(ImageDraw.Draw(Image.new("RGBA", (10, 10))), 0, 0, 64)
    w = int(probe) + 8
    save(layer(w, 84, lambda d: brand(d, 4, 42, 64)), "ddu_splash.png")


BLUE = [(0, 26, 44), (0, 60, 92), (16, 146, 224), (26, 172, 250)]
RED = [(44, 0, 4), (96, 4, 12), (222, 26, 36), (255, 48, 56)]


def arc(c, r0, r1, rim):
    s = r1 - r0
    st = [(r0 - .6, c[0] + (0,)), (r0, c[0] + (235,)), (r0 + s * .45, c[1] + (255,)), (r0 + s * .62, c[2] + (255,)), (r1, c[3] + (255,))]
    return st + ([(r1 + .4, (255, 255, 255, 255)), (r1 + 1.8, (255, 255, 255, 255)), (r1 + 2.6, (255, 255, 255, 0))] if rim
                 else [(r1 + .7, c[3] + (0,))])


if __name__ == "__main__":
    face(); led(); thermometer(); oil_can(); splash()
    for n, c in (("blue", BLUE), ("red", RED)):
        half_ring("ddu_arc_%s.png" % n, 128, arc(c, 88, 128, True), 280)
        half_ring("ddu_fuel_%s.png" % n, 52, arc(c, 35, 52, False), 112)
    needle("ddu_needle.png", 62, 8)
