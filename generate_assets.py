#!/usr/bin/env python3
"""Generate every PNG the Kindle extension needs (run on a developer machine, not the Kindle).

    pip install pillow
    python3 generate_assets.py

All images are 8-bit grayscale, white (#FFFFFF) background, black (#000000) line art.
Drawing happens at 4x and is downsampled, which gives clean anti-aliased edges on e-ink.
"""
import math
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
K = 4  # supersampling factor
BLACK, WHITE, GRAY, LIGHT = 0, 255, 136, 210


class Cv:
    """A canvas whose methods take final-size coordinates and scale them by K."""

    def __init__(self, w, h, lw=3):
        self.w, self.h, self.lw = w, h, lw
        self.img = Image.new("L", (w * K, h * K), WHITE)
        self.d = ImageDraw.Draw(self.img)

    def _p(self, pts):
        return [(x * K, y * K) for x, y in pts]

    def _b(self, box):
        x0, y0, x1, y1 = box
        return [x0 * K, y0 * K, x1 * K, y1 * K]

    def W(self, lw):
        return max(1, int(round((self.lw if lw is None else lw) * K)))

    def line(self, pts, lw=None, fill=BLACK):
        w = self.W(lw)
        p = self._p(pts)
        self.d.line(p, fill=fill, width=w, joint="curve")
        r = w / 2
        for x, y in (p[0], p[-1]):  # round caps
            self.d.ellipse([x - r, y - r, x + r, y + r], fill=fill)

    def poly(self, pts, fill=WHITE, outline=BLACK, lw=None):
        p = self._p(pts)
        if fill is not None:
            self.d.polygon(p, fill=fill)
        if outline is not None:
            self.line(list(pts) + [pts[0]], lw=lw, fill=outline)

    def ellipse(self, box, fill=WHITE, outline=BLACK, lw=None):
        self.d.ellipse(self._b(box), fill=fill, outline=outline,
                       width=self.W(lw) if outline is not None else 0)

    def circle(self, cx, cy, r, **kw):
        self.ellipse((cx - r, cy - r, cx + r, cy + r), **kw)

    def rrect(self, box, r, fill=WHITE, outline=BLACK, lw=None):
        self.d.rounded_rectangle(self._b(box), radius=r * K, fill=fill, outline=outline,
                                 width=self.W(lw) if outline is not None else 0)

    def arc(self, box, a0, a1, lw=None, fill=BLACK):
        self.d.arc(self._b(box), a0, a1, fill=fill, width=self.W(lw))

    def pie(self, box, a0, a1, fill=WHITE, outline=BLACK, lw=None):
        self.d.pieslice(self._b(box), a0, a1, fill=fill, outline=outline,
                        width=self.W(lw) if outline is not None else 0)

    def chord(self, box, a0, a1, fill=WHITE, outline=BLACK, lw=None):
        self.d.chord(self._b(box), a0, a1, fill=fill, outline=outline,
                     width=self.W(lw) if outline is not None else 0)

    def save(self, path):
        out = self.img.resize((self.w, self.h), Image.LANCZOS)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        out.save(path, optimize=True)
        print("wrote", os.path.relpath(path, HERE))


# --- weather icons -----------------------------------------------------------------------------

def sun(c, cx, cy, r, rays=True):
    c.circle(cx, cy, r)
    if rays:
        for i in range(8):
            a = math.radians(i * 45)
            r0, r1 = r * 1.45, r * 1.95
            c.line([(cx + r0 * math.cos(a), cy + r0 * math.sin(a)),
                    (cx + r1 * math.cos(a), cy + r1 * math.sin(a))])


def moon(c, cx, cy, r):
    c.circle(cx, cy, r, fill=BLACK, outline=None)
    c.circle(cx + r * 0.55, cy - r * 0.35, r * 0.85, fill=WHITE, outline=None)


def cloud(c, x, y, w, h, fill=WHITE):
    """Cloud in the box (x, y, w, h): union of circles over a flat base, outlined."""
    lw = c.lw
    parts = [
        ("c", x + w * 0.30, y + h * 0.62, h * 0.36),
        ("c", x + w * 0.55, y + h * 0.42, h * 0.42),
        ("c", x + w * 0.78, y + h * 0.64, h * 0.32),
        ("r", x + w * 0.18, y + h * 0.60, x + w * 0.86, y + h * 0.96),
    ]
    for color, grow in ((BLACK, lw), (fill, 0)):
        for p in parts:
            if p[0] == "c":
                _, cx, cy, r = p
                c.circle(cx, cy, r + grow, fill=color, outline=None)
            else:
                _, x0, y0, x1, y1 = p
                rr = (y1 - y0) / 2
                c.rrect((x0 - grow, y0 - grow, x1 + grow, y1 + grow), rr + grow, fill=color, outline=None)


def drops(c, x, y, w, n, length):
    for i in range(n):
        dx = x + w * (i + 0.5) / n
        c.line([(dx + length * 0.25, y), (dx - length * 0.25, y + length)])


def flakes(c, x, y, w, n, r):
    for i in range(n):
        fx = x + w * (i + 0.5) / n
        fy = y + (r * 1.6 if i % 2 else 0)
        for a in (0, 60, 120):
            t = math.radians(a)
            c.line([(fx - r * math.cos(t), fy - r * math.sin(t)),
                    (fx + r * math.cos(t), fy + r * math.sin(t))], lw=c.lw * 0.8)


def bolt(c, x, y, s):
    c.poly([(x + 0.55 * s, y), (x + 0.1 * s, y + 0.55 * s), (x + 0.42 * s, y + 0.55 * s),
            (x + 0.25 * s, y + s), (x + 0.85 * s, y + 0.38 * s), (x + 0.52 * s, y + 0.38 * s),
            (x + 0.75 * s, y)], fill=BLACK, outline=BLACK, lw=c.lw * 0.5)


def weather_icons(out):
    # Large: 145x115
    W, H = 145, 115
    c = Cv(W, H, 5); sun(c, 72, 57, 25); c.save(f"{out}/sun.png")
    c = Cv(W, H, 5); moon(c, 72, 57, 38); c.save(f"{out}/moon.png")
    c = Cv(W, H, 5); sun(c, 50, 38, 18); cloud(c, 28, 30, 108, 66); c.save(f"{out}/partly.png")
    c = Cv(W, H, 5); cloud(c, 12, 18, 122, 80); c.save(f"{out}/cloud.png")
    c = Cv(W, H, 5); cloud(c, 12, 8, 122, 70); drops(c, 30, 86, 85, 4, 22); c.save(f"{out}/rain.png")
    c = Cv(W, H, 5); cloud(c, 12, 8, 122, 70); flakes(c, 32, 90, 82, 3, 9); c.save(f"{out}/snow.png")
    c = Cv(W, H, 5); cloud(c, 12, 8, 122, 70); bolt(c, 58, 62, 50); c.save(f"{out}/storm.png")
    c = Cv(W, H, 5); cloud(c, 12, 8, 122, 62)
    for i, yy in enumerate((84, 96, 108)):
        c.line([(24 + 10 * (i % 2), yy), (120 - 10 * (i % 2), yy)])
    c.save(f"{out}/fog.png")
    # Small: 44x44
    S = 44
    c = Cv(S, S, 2.2); sun(c, 22, 22, 8); c.save(f"{out}/sun_sm.png")
    c = Cv(S, S, 2.2); moon(c, 22, 22, 13); c.save(f"{out}/moon_sm.png")
    c = Cv(S, S, 2.2); sun(c, 15, 14, 6); cloud(c, 7, 13, 35, 24); c.save(f"{out}/partly_sm.png")
    c = Cv(S, S, 2.2); cloud(c, 3, 9, 38, 27); c.save(f"{out}/cloud_sm.png")
    c = Cv(S, S, 2.2); cloud(c, 3, 5, 38, 23); drops(c, 10, 31, 25, 3, 9); c.save(f"{out}/rain_sm.png")
    c = Cv(S, S, 2.2); cloud(c, 3, 5, 38, 23); flakes(c, 10, 34, 25, 3, 3.5); c.save(f"{out}/snow_sm.png")
    c = Cv(S, S, 2.2); cloud(c, 3, 5, 38, 23); bolt(c, 16, 22, 18); c.save(f"{out}/storm_sm.png")
    c = Cv(S, S, 2.2); cloud(c, 3, 4, 38, 22)
    for yy in (31, 37):
        c.line([(8, yy), (36, yy)])
    c.save(f"{out}/fog_sm.png")


# --- clothing icons (72x72) -----------------------------------------------------------------------

def garment(c, top, bottom, sleeve_len, neck="round", body_w=34, sh_w=46, sleeve_end_w=12):
    """Front view of a top: shoulders at y=top, hem at y=bottom, sleeves of sleeve_len."""
    cx = 36
    bw, sw = body_w / 2, sh_w / 2
    a = math.radians(55)  # sleeve angle down from horizontal
    sx, sy = cx + sw, top + 2
    ex, ey = sx + sleeve_len * math.cos(a) * 0.55, sy + sleeve_len * math.sin(a)
    nx, ny = ex - sleeve_end_w * math.sin(a), ey + sleeve_end_w * math.cos(a) * 0.6
    right = [(cx + 7, top), (sx, sy), (ex, ey), (nx - 1, ny), (cx + bw, top + 18), (cx + bw, bottom)]
    left = [(2 * cx - x, y) for x, y in reversed(right)]
    c.poly(right + left)
    if neck == "round":
        c.chord((cx - 7, top - 6, cx + 7, top + 7), 0, 180, fill=WHITE)
    elif neck == "v":
        c.line([(cx - 7, top), (cx, top + 10), (cx + 7, top)])


def ic_beanie(c):
    c.chord((14, 16, 58, 62), 180, 360)
    c.rrect((12, 38, 60, 50), 3)
    for x in range(18, 58, 7):
        c.line([(x, 41), (x, 47)], lw=1.5)
    c.circle(36, 13, 5)


def ic_neckwarmer(c):
    c.rrect((18, 20, 54, 54), 6)
    c.ellipse((18, 14, 54, 26))
    c.ellipse((24, 17, 48, 23), fill=WHITE, lw=1.5)
    for y in (34, 42):
        c.line([(19, y), (53, y)], lw=1.5)


def ic_coat(c):
    garment(c, 10, 64, 36, neck="v", body_w=40, sh_w=46)
    c.line([(36, 20), (36, 64)])
    for y in (28, 38, 48):
        c.circle(31, y, 1.6, fill=BLACK, outline=None)
        c.circle(41, y, 1.6, fill=BLACK, outline=None)
    c.line([(20, 52), (28, 52)], lw=2)
    c.line([(44, 52), (52, 52)], lw=2)


def mitten(c, x, y, flip=False):
    pts = [(0, 10), (2, 2), (8, 0), (14, 2), (16, 10), (16, 30), (0, 30)]
    thumb = [(16, 14), (21, 11), (23, 15), (17, 22)]
    f = (lambda p: (x + 16 - p[0], y + p[1])) if flip else (lambda p: (x + p[0], y + p[1]))
    c.poly([f(p) for p in thumb])
    c.poly([f(p) for p in pts])
    c.rrect((x - 1, y + 28, x + 17, y + 36), 2, fill=LIGHT)


def ic_mittens(c):
    mitten(c, 10, 16, flip=True)
    mitten(c, 46, 16)


def pants(c, short=False, flare=False):
    bottom = 40 if short else 64
    crotch = 26 if short else 28
    c.poly([(18, 10), (54, 10), (57, bottom), (39, bottom), (36, crotch), (33, bottom), (15, bottom)])
    c.line([(18, 16), (54, 16)], lw=2)


def ic_pants(c):
    pants(c)


def ic_jeans(c):
    pants(c)
    c.arc((40, 10, 54, 26), 90, 180, lw=1.5)
    c.arc((18, 10, 32, 26), 0, 90, lw=1.5)
    c.line([(36, 16), (36, 24)], lw=1.5)
    c.line([(22, 58), (29, 58)], lw=1.2)
    c.line([(43, 58), (50, 58)], lw=1.2)


def ic_shorts(c):
    pants(c, short=True)
    c.line([(18, 34), (31, 34)], lw=1.2)
    c.line([(41, 34), (54, 34)], lw=1.2)


def boot(c, x, y, tall=36, fill=WHITE):
    c.poly([(x, y), (x + 14, y), (x + 14, y + tall), (x + 26, y + tall + 4), (x + 28, y + tall + 10),
            (x, y + tall + 10)], fill=fill)
    c.line([(x, y + tall + 6), (x + 28, y + tall + 6)], lw=1.5)


def ic_boots(c):
    boot(c, 10, 12)
    boot(c, 36, 16)


def ic_umbrella(c):
    c.chord((8, 8, 64, 52), 180, 360)
    for x in (22, 36, 50):
        c.arc((x - 7, 26, x + 7, 36), 180, 360, lw=2)
    c.line([(36, 8), (36, 4)])
    c.line([(36, 30), (36, 58)])
    c.arc((28, 52, 36, 64), 0, 180)


def ic_hood(c):
    c.pie((12, 8, 60, 70), 180, 360)
    c.rrect((12, 38, 60, 64), 6)
    c.ellipse((22, 22, 50, 58), fill=WHITE)
    c.line([(28, 58), (26, 68)], lw=1.5)
    c.line([(44, 58), (46, 68)], lw=1.5)


def ic_raincoat(c):
    garment(c, 18, 66, 30, neck=None, body_w=40)
    c.chord((24, 4, 48, 30), 180, 360)
    c.line([(36, 20), (36, 66)])
    c.rrect((20, 46, 30, 54), 1)
    c.rrect((42, 46, 52, 54), 1)
    for y in (28, 36):
        c.circle(40, y, 1.5, fill=BLACK, outline=None)


def ic_sweater(c):
    garment(c, 12, 62, 40, neck="round", body_w=36)
    for x in range(26, 48, 5):
        c.line([(x, 56), (x, 62)], lw=1.2)
    c.line([(20, 34), (52, 34)], lw=1.2)
    c.line([(20, 38), (52, 38)], lw=1.2)


def ic_cap(c):
    c.chord((14, 18, 54, 58), 180, 360)
    c.poly([(14, 38), (54, 38), (66, 44), (60, 48), (14, 46)])
    c.circle(34, 18, 2.5, fill=BLACK, outline=None)
    c.line([(34, 20), (34, 38)], lw=1.5)


def ic_scarf(c):
    c.rrect((14, 12, 58, 26), 6)
    c.poly([(40, 22), (50, 22), (54, 58), (44, 58)])
    for x in (45, 48, 51, 54):
        c.line([(x - 1, 58), (x - 1, 64)], lw=1.4)
    c.line([(43, 34), (51, 34)], lw=1.5)
    c.line([(44, 44), (52, 44)], lw=1.5)


def ic_jacket(c):
    garment(c, 12, 58, 34, neck="round", body_w=38)
    c.line([(36, 14), (36, 58)])
    c.rrect((20, 52, 52, 60), 2)
    c.line([(22, 40), (28, 40)], lw=2)
    c.line([(44, 40), (50, 40)], lw=2)


def ic_shirt(c):
    garment(c, 12, 62, 22, neck=None, body_w=34)
    c.poly([(29, 11), (36, 20), (30, 24)], fill=WHITE)
    c.poly([(43, 11), (36, 20), (42, 24)], fill=WHITE)
    c.line([(36, 20), (36, 62)], lw=1.5)
    for y in (30, 40, 50):
        c.circle(38.5, y, 1.4, fill=BLACK, outline=None)


def ic_tshirt(c):
    garment(c, 14, 60, 16, neck="round", body_w=36, sleeve_end_w=13)


def ic_sneakers(c):
    c.poly([(8, 30), (26, 30), (34, 40), (60, 44), (64, 52), (64, 56), (8, 56)])
    c.rrect((6, 54, 66, 62), 3, fill=LIGHT)
    for x in (24, 30, 36):
        c.line([(x, 38), (x + 6, 34)], lw=1.5)
    c.line([(8, 46), (60, 50)], lw=1.2)


def ic_glasses(c):
    c.rrect((6, 28, 32, 46), 7, fill=BLACK)
    c.rrect((40, 28, 66, 46), 7, fill=BLACK)
    c.arc((30, 26, 42, 36), 180, 360)
    c.line([(6, 32), (2, 26)])
    c.line([(66, 32), (70, 26)])


def ic_sunhat(c):
    c.ellipse((4, 36, 68, 54))
    c.chord((20, 14, 52, 58), 180, 360)
    c.rrect((20, 32, 52, 38), 1, fill=BLACK, outline=None)


def ic_sunscreen(c):
    c.rrect((22, 18, 50, 64), 6)
    c.rrect((28, 8, 44, 18), 2, fill=GRAY)
    c.circle(36, 41, 6)
    for i in range(8):
        a = math.radians(i * 45)
        c.line([(36 + 9 * math.cos(a), 41 + 9 * math.sin(a)), (36 + 12 * math.cos(a), 41 + 12 * math.sin(a))], lw=1.5)


def ic_sandals(c):
    for x0 in (6, 38):
        c.rrect((x0, 14, x0 + 26, 64), 12)
        c.arc((x0 + 2, 26, x0 + 24, 44), 180, 360)
        c.line([(x0 + 2, 44), (x0 + 24, 44)])
        c.line([(x0 + 13, 26), (x0 + 13, 18)], lw=2)


CLOTHES = {
    "beanie": ic_beanie, "neckwarmer": ic_neckwarmer, "coat": ic_coat, "mittens": ic_mittens,
    "pants": ic_pants, "boots": ic_boots, "umbrella": ic_umbrella, "hood": ic_hood,
    "raincoat": ic_raincoat, "sweater": ic_sweater, "cap": ic_cap, "scarf": ic_scarf,
    "jacket": ic_jacket, "shirt": ic_shirt, "jeans": ic_jeans, "sneakers": ic_sneakers,
    "glasses": ic_glasses, "sunhat": ic_sunhat, "tshirt": ic_tshirt, "sunscreen": ic_sunscreen,
    "shorts": ic_shorts, "sandals": ic_sandals,
}


# --- Lego minifigure (175x245) --------------------------------------------------------------------

def hand(c, cx, cy):
    c.arc((cx - 9, cy - 9, cx + 9, cy + 9), 300, 240, lw=3)


def lego(variant):
    c = Cv(175, 245, 3)
    cx = 87.5
    cold, rain, mild, warm = (variant == v for v in ("cold", "rain", "mild", "warm"))

    if rain:  # umbrella held in the right hand, behind the figure
        c.line([(146, 36), (146, 176)])
        c.chord((96, 6, 175, 66), 180, 360)
        for x in (109, 127, 145, 163):
            c.arc((x - 9, 28, x + 9, 42), 180, 360, lw=2)

    # legs and feet
    leg_fill = WHITE
    c.rrect((52, 158, 123, 174), 3, fill=leg_fill)                 # hips
    c.poly([(53, 174), (86, 174), (86, 224), (53, 224)], fill=leg_fill)
    c.poly([(89, 174), (122, 174), (122, 224), (89, 224)], fill=leg_fill)
    if warm:  # shorts: bare legs under the hem
        c.line([(53, 196), (86, 196)])
        c.line([(89, 196), (122, 196)])
    if mild or rain:  # jeans seams
        c.line([(69, 178), (69, 222)], lw=1.2)
        c.line([(106, 178), (106, 222)], lw=1.2)
    if cold:  # snow pants: knee pads
        c.rrect((57, 194, 82, 206), 3, fill=LIGHT, lw=1.5)
        c.rrect((93, 194, 118, 206), 3, fill=LIGHT, lw=1.5)
    # shoes
    if cold or rain:
        c.rrect((50, 216, 88, 240), 4, fill=GRAY)
        c.rrect((87, 216, 125, 240), 4, fill=GRAY)
        c.line([(51, 226), (87, 226)], lw=1.5)
        c.line([(88, 226), (124, 226)], lw=1.5)
    elif warm:  # sandals
        c.rrect((50, 230, 88, 240), 3, fill=GRAY)
        c.rrect((87, 230, 125, 240), 3, fill=GRAY)
        c.line([(56, 224), (82, 230)], lw=2.5)
        c.line([(93, 224), (119, 230)], lw=2.5)
    else:  # sneakers
        c.rrect((50, 222, 88, 240), 5)
        c.rrect((87, 222, 125, 240), 5)
        c.line([(51, 234), (87, 234)], lw=1.5)
        c.line([(88, 234), (124, 234)], lw=1.5)

    # arms (behind the torso edges) and hands
    sleeve = LIGHT if cold else WHITE
    for s in (-1, 1):
        x_sh, x_el = cx + s * 38, cx + s * 52
        arm = [(x_sh, 98), (x_sh + s * 10, 96), (x_el + s * 4, 150), (x_el - s * 12, 154)]
        c.poly(arm, fill=sleeve)
        if warm:  # T-shirt: short sleeve, bare forearm
            c.line([(x_sh + s * 2, 116), (x_sh + s * 14, 114)])
        if cold:  # puffy sleeves
            c.line([(x_sh + s * 3, 116), (x_sh + s * 15, 114)], lw=1.5)
            c.line([(x_sh + s * 6, 134), (x_sh + s * 18, 132)], lw=1.5)
        hx = x_el - s * 4
        if cold:
            c.rrect((hx - 10, 150, hx + 10, 172), 6, fill=BLACK)
        else:
            hand(c, hx, 162)

    # torso
    torso = [(cx - 32, 94), (cx + 32, 94), (cx + 38, 158), (cx - 38, 158)]
    c.poly(torso, fill=LIGHT if cold else WHITE)
    if cold:
        for y in (112, 130, 146):
            c.line([(cx - 33 - (y - 94) * 0.1, y), (cx + 33 + (y - 94) * 0.1, y)], lw=1.5)
        c.line([(cx, 96), (cx, 158)], lw=2.5)
        c.rrect((cx - 30, 88, cx + 30, 102), 6, fill=WHITE)   # scarf
        c.poly([(cx + 10, 100), (cx + 22, 100), (cx + 24, 128), (cx + 12, 128)], fill=WHITE, lw=2)
    elif rain:
        c.line([(cx, 96), (cx, 158)], lw=2)
        for y in (112, 126, 140):
            c.circle(cx + 6, y, 2, fill=BLACK, outline=None)
        c.rrect((cx - 30, 138, cx - 12, 148), 2, lw=1.8)
        c.rrect((cx + 12, 138, cx + 30, 148), 2, lw=1.8)
    elif mild:
        c.poly([(cx - 14, 94), (cx, 112), (cx + 14, 94)], fill=WHITE, lw=2)  # collar
        c.line([(cx, 112), (cx, 158)], lw=2)
        c.line([(cx - 28, 140), (cx - 16, 140)], lw=2)
        c.line([(cx + 16, 140), (cx + 28, 140)], lw=2)
    else:  # warm: T-shirt with a sun print
        c.arc((cx - 10, 88, cx + 10, 104), 0, 180, lw=2)
        sun(c, cx, 128, 6)
        c.lw = 3

    # neck and head
    c.rrect((cx - 14, 86, cx + 14, 96), 2)
    c.rrect((cx - 26, 40, cx + 26, 90), 12)
    if not (cold or rain):
        c.rrect((cx - 11, 28, cx + 11, 42), 3) if not mild else None
    # face
    if warm:
        c.rrect((cx - 21, 56, cx - 3, 67), 4, fill=BLACK)
        c.rrect((cx + 3, 56, cx + 21, 67), 4, fill=BLACK)
        c.line([(cx - 3, 59), (cx + 3, 59)], lw=2)
    else:
        c.circle(cx - 9, 61, 3, fill=BLACK, outline=None)
        c.circle(cx + 9, 61, 3, fill=BLACK, outline=None)
    c.arc((cx - 11, 64, cx + 11, 80), 20, 160, lw=2.5)
    # headgear
    if cold:  # beanie with pompom
        c.chord((cx - 29, 22, cx + 29, 74), 180, 360, fill=LIGHT)
        c.rrect((cx - 30, 42, cx + 30, 54), 4, fill=WHITE)
        c.circle(cx, 18, 7, fill=WHITE)
    elif rain:  # hood around the face
        c.arc((cx - 36, 26, cx + 36, 100), 180, 360, lw=3)
        c.line([(cx - 36, 63), (cx - 33, 92)])
        c.line([(cx + 36, 63), (cx + 33, 92)])
        c.line([(cx - 10, 92), (cx - 12, 104)], lw=1.5)
    elif mild:  # cap with visor
        c.chord((cx - 27, 22, cx + 27, 66), 180, 360, fill=WHITE)
        c.poly([(cx - 27, 44), (cx + 27, 44), (cx + 46, 50), (cx + 40, 54), (cx - 27, 52)], fill=GRAY, lw=2.5)
        c.circle(cx, 23, 2.5, fill=BLACK, outline=None)
    c.save(os.path.join(HERE, "icons", "lego", f"lego_{variant}.png"))


# --- UI buttons (64x64) ---------------------------------------------------------------------------

def ui_buttons(out):
    c = Cv(64, 64, 3)
    c.rrect((2, 2, 62, 62), 12)
    for y in (22, 32, 42):
        c.line([(18, y), (46, y)], lw=4)
    c.save(f"{out}/btn_menu.png")
    c = Cv(64, 64, 3)
    c.rrect((2, 2, 62, 62), 12)
    c.line([(21, 21), (43, 43)], lw=4)
    c.line([(43, 21), (21, 43)], lw=4)
    c.save(f"{out}/btn_close.png")


def main():
    weather_icons(os.path.join(HERE, "icons", "weather"))
    for name, fn in CLOTHES.items():
        c = Cv(72, 72, 3)
        fn(c)
        c.save(os.path.join(HERE, "icons", "clothes", f"{name}.png"))
    for v in ("cold", "rain", "mild", "warm"):
        lego(v)
    ui_buttons(os.path.join(HERE, "icons", "ui"))


if __name__ == "__main__":
    main()
