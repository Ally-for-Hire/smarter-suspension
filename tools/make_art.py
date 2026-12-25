"""Draws the README and Workshop art for Smarter Suspension in the tool's own HL2 / HEV style.

    python tools/make_art.py            -> docs/images/*.png, docs/images/*.gif and docs/images/workshop_icon.gif (Workshop preview)

Needs Pillow, the Trebuchet MS font (ships with Windows; pass --fonts DIR elsewhere) and LuaJIT on PATH: the
animations run lua/smarter_suspension/motion.lua (the exact model behind the in-game preview) through
tools/motion_dump.lua and only draw what it returns. Stills are drawn at 4x and animations at 2x, then downsampled.
"""
import argparse
import json
import math
import os
import subprocess

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

AMBER = (255, 208, 64)
AMBER_DIM = (120, 97, 30)
AMBER_DARK = (70, 57, 18)
ORANGE = (255, 120, 0)
RED = (255, 48, 0)
WHITE = (235, 235, 235)
BLUE = (120, 190, 255)
BOX = (14, 11, 5)
BG0, BG1 = (6, 5, 3), (26, 21, 10)
SS = 4  # supersampling

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


_BG_CACHE, _FONT_CACHE = {}, {}


class Canvas:
    def __init__(self, w, h, fonts, ss=SS):
        self.w, self.h, self.ss = w, h, ss
        key = (w, h, ss)
        if key not in _BG_CACHE:
            bg = Image.new("RGB", (w * ss, h * ss), BG0)
            d = ImageDraw.Draw(bg)
            for y in range(h * ss):  # soft vertical vignette
                t = max(0.0, min(1.0, 1 - abs(y / (h * ss) - 0.55) * 1.6))
                c = tuple(int(BG0[i] + (BG1[i] - BG0[i]) * t) for i in range(3))
                d.line([(0, y), (w * ss, y)], fill=c)
            _BG_CACHE[key] = bg
        self.img = _BG_CACHE[key].copy()
        self.d = ImageDraw.Draw(self.img)
        self.glow = Image.new("RGB", (w * ss, h * ss), (0, 0, 0))
        self.g = ImageDraw.Draw(self.glow)
        self.fonts = fonts

    def font(self, size, bold=True):
        key = (size, bold, self.ss)
        if key not in _FONT_CACHE:
            name = "trebucbd.ttf" if bold else "trebuc.ttf"
            _FONT_CACHE[key] = ImageFont.truetype(os.path.join(self.fonts, name), int(size * self.ss))
        return _FONT_CACHE[key]

    def tw(self, s, size, bold=True):
        return self.d.textlength(s, font=self.font(size, bold)) / self.ss

    def p(self, v):
        return int(round(v * self.ss))

    def poly(self, pts, outline=AMBER, width=2, fill=None):
        q = [(self.p(x), self.p(y)) for x, y in pts]
        if fill:
            self.d.polygon(q, fill=fill)
        self.d.line(q + [q[0]], fill=outline, width=self.p(width), joint="curve")

    def box(self, x0, y0, x1, y1, r=8, outline=AMBER, width=2, fill=BOX):
        p = self.p
        self.d.rounded_rectangle([p(x0), p(y0), p(x1), p(y1)], radius=p(r), fill=fill, outline=outline, width=p(width))

    def text(self, xy, s, size, fill=AMBER, anchor="la", glow=False, bold=True):
        f = self.font(size, bold)
        xy = (self.p(xy[0]), self.p(xy[1]))
        if glow:
            self.g.text(xy, s, font=f, fill=fill, anchor=anchor)
        self.d.text(xy, s, font=f, fill=fill, anchor=anchor)

    def line(self, pts, fill=AMBER, width=2, glow=False):
        q = [(self.p(x), self.p(y)) for x, y in pts]
        if glow:
            self.g.line(q, fill=fill, width=self.p(width * 3), joint="curve")
        self.d.line(q, fill=fill, width=self.p(width), joint="curve")

    def circle(self, cx, cy, r, outline=AMBER, width=3, fill=None, glow=False):
        b = [self.p(cx - r), self.p(cy - r), self.p(cx + r), self.p(cy + r)]
        if glow:
            self.g.ellipse(b, outline=outline, width=self.p(width * 3))
        self.d.ellipse(b, outline=outline, width=self.p(width), fill=fill)

    def brackets(self, x0, y0, x1, y1, L=22, col=WHITE, width=3):
        for (cx, cy, sx, sy) in ((x0, y0, 1, 1), (x1, y0, -1, 1), (x0, y1, 1, -1), (x1, y1, -1, -1)):
            self.line([(cx, cy), (cx + sx * L, cy)], col, width)
            self.line([(cx, cy), (cx, cy + sy * L)], col, width)

    def keycap(self, x, cy, label, size=18):
        f = self.font(size)
        tw = self.d.textlength(label, font=f) / self.ss
        w, h = tw + 18, size + 12
        self.box(x, cy - h / 2, x + w, cy + h / 2, r=5, outline=AMBER, width=2, fill=(0, 0, 0))
        self.text((x + w / 2, cy), label, size, AMBER, anchor="mm")
        return w

    def render(self, bloom=0.22, scanlines=True):
        glow = self.glow.filter(ImageFilter.GaussianBlur(self.p(8)))
        out = ImageChops.add(self.img, glow.point(lambda v: int(v * bloom)))
        if scanlines:
            sl = ImageDraw.Draw(out)
            for y in range(0, self.h * self.ss, self.p(3)):
                sl.line([(0, y), (self.w * self.ss, y)], fill=(0, 0, 0), width=1)
        return out.resize((self.w, self.h), Image.LANCZOS)

    def save(self, path, fmt="PNG", bloom=0.22, scanlines=True):
        out = self.render(bloom, scanlines)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if fmt == "JPEG":
            out.save(path, "JPEG", quality=92)
        else:
            out.save(path, "PNG", optimize=True)
        print("wrote", os.path.relpath(path, ROOT), out.size)


def rig(c, ox, oy, k=1.0):
    """Side view of one wheel station: hull plate, spring, arm, wheel, travel rail, HEV brackets."""
    def P(x, y):
        return (ox + x * k, oy + y * k)

    hull_y = 0
    x0, y0 = P(-186, hull_y - 22)
    x1, y1 = P(186, hull_y + 6)
    c.box(x0, y0, x1, y1, r=8 * k, outline=AMBER, width=3 * k)
    for x in range(-160, 176, 24):
        a, b = P(x, hull_y - 19), P(x, hull_y + 3)
        c.line([a, b], AMBER_DARK, 1 * k)
    wx, wy, wr = 0, 122, 62
    ax, ay = 44, hull_y + 6
    pts = []
    turns = 7
    for i in range(turns * 2 + 1):
        u = i / (turns * 2)
        off = 0 if i in (0, turns * 2) else (13 if i % 2 == 0 else -13)
        pts.append(P(ax + (wx - ax) * u + off, ay + (wy - ay) * u))
    c.line(pts, AMBER, 4 * k, glow=True)
    c.line([P(ax - 26, ay), P(wx - 18, wy - 34)], WHITE, 3 * k)
    c.line([P(-106, hull_y + 6), P(wx, wy)], ORANGE, 3 * k)
    cx, cy = P(wx, wy)
    c.circle(cx, cy, wr * k, AMBER, 5 * k, fill=BOX, glow=True)
    c.circle(cx, cy, (wr - 14) * k, AMBER_DIM, 2 * k)
    for j in range(3):
        a = -math.pi / 2 + j * 2 * math.pi / 3 + 0.35
        c.line([P(wx, wy), P(wx + math.cos(a) * (wr - 16), wy + math.sin(a) * (wr - 16))], AMBER, 4 * k)
    c.circle(cx, cy, 15 * k, BLUE, 3 * k)  # axle bearing
    c.circle(cx, cy, 9 * k, AMBER, 1, fill=AMBER)
    c.line([P(-216, wy + wr + 2), P(216, wy + wr + 2)], (90, 74, 24), 2 * k)
    c.line([P(wx + 92, wy - 46), P(wx + 92, wy + 30)], WHITE, 3 * k)
    c.line([P(wx + 84, wy - 46), P(wx + 100, wy - 46)], RED, 4 * k)
    c.line([P(wx + 84, wy + 30), P(wx + 100, wy + 30)], WHITE, 4 * k)
    bx0, by0 = P(wx - wr - 16, wy - wr - 16)
    bx1, by1 = P(wx + wr + 16, wy + wr + 16)
    c.brackets(bx0, by0, bx1, by1, L=26 * k, col=WHITE, width=4 * k)


def logo(fonts, path, fmt):
    c = Canvas(512, 512, fonts)
    c.text((256, 52), "SMARTER", 30, glow=True, anchor="ma")
    c.text((256, 88), "SUSPENSION", 62, glow=True, anchor="ma")
    c.line([(150, 172), (362, 172)], (160, 128, 40), 2)
    rig(c, 256, 250)
    c.save(path, fmt)


def banner(fonts, path):
    c = Canvas(1280, 420, fonts)
    rig(c, 1010, 128, 1.05)
    c.text((80, 92), "SMARTER", 34, glow=True)
    c.text((76, 128), "SUSPENSION", 92, glow=True)
    c.line([(80, 248), (640, 248)], (160, 128, 40), 2)
    c.text((80, 270), "A Garry's Mod tool. Bring your wheels or let it make them:", 24, WHITE, bold=False)
    c.text((80, 304), "a level, damped suspension from your contraption's real masses.", 24, WHITE, bold=False)
    x = 80
    for tag in ("4 CONSTRAINTS PER WHEEL", "ADVDUPE2 SAFE", "NO CONTENT NEEDED"):
        f = c.font(15)
        tw = c.d.textlength(tag, font=f) / c.ss
        c.box(x, 350, x + tw + 26, 380, r=6, outline=AMBER, width=2)
        c.text((x + 13, 365), tag, 15, AMBER, anchor="lm")
        x += tw + 40
    c.save(path)


def steps(fonts, path):
    c = Canvas(1280, 340, fonts)
    c.text((640, 34), "HOW TO USE", 26, AMBER, anchor="ma", glow=True)
    cards = [
        ("1", "YOUR VEHICLE", [("key", "RMB")], "Right click any part of it.", "No wheels? Shift + right click makes them."),
        ("2", "LOOK", [("key", "LMB")], "The tool shows the wheels it found.", "Left click one to add it or leave it out."),
        ("3", "BUILD", [("key", "RMB")], "Right click it again.", "Then unfreeze it: physgun, press R."),
    ]
    w, gap, x = 380, 30, 640 - (3 * 380 + 2 * 30) / 2
    for i, (num, title, keys, l1, l2) in enumerate(cards):
        cur = i == 2
        c.box(x, 90, x + w, 300, r=10, outline=AMBER if cur else AMBER_DIM, width=3 if cur else 2,
              fill=(30, 24, 8) if cur else BOX)
        c.text((x + 18, 104), num, 20, AMBER)
        c.text((x + w / 2, 128), title, 34, AMBER, anchor="ma", glow=cur)
        kw = 0
        f = c.font(18)
        for kind, lab in keys:
            kw += (c.d.textlength(lab, font=f) / c.ss + 18 if kind == "key" else 22) + 8
        kx = x + w / 2 - kw / 2
        for kind, lab in keys:
            if kind == "key":
                kx += c.keycap(kx, 205, lab) + 8
            else:
                c.text((kx + 8, 205), lab, 22, WHITE, anchor="lm")
                kx += 30
        c.text((x + w / 2, 244), l1, 19, WHITE, anchor="ma", bold=False)
        c.text((x + w / 2, 270), l2, 17, WHITE if "Shift" in l2 else AMBER_DIM, anchor="ma", bold=False)
        if i < 2:
            ax = x + w + gap / 2
            c.line([(ax - 6, 185), (ax + 6, 195), (ax - 6, 205)], AMBER, 3)
        x += w + gap
    c.save(path)


def install(fonts, path):
    c = Canvas(1280, 300, fonts)
    c.text((640, 30), "INSTALL", 26, AMBER, anchor="ma", glow=True)
    c.box(120, 80, 1160, 270, r=10)
    rows = [
        ("steamapps/common/GarrysMod/garrysmod/addons/", AMBER_DIM, 0),
        ("smarter_suspension/", AMBER, 1),
        ("addon.json", WHITE, 2),
        ("lua/", WHITE, 2),
    ]
    y = 110
    for txt, col, depth in rows:
        x = 160 + depth * 34
        if depth:
            c.line([(x - 22, y - 16), (x - 22, y + 2), (x - 8, y + 2)], AMBER_DARK, 2)
        c.text((x, y - 12), txt, 24, col, bold=depth == 1)
        y += 40
    c.brackets(150 + 34, 132, 520, 178, L=14, col=WHITE, width=3)
    c.text((560, 145), "the folder from the release zip goes here", 20, WHITE, bold=False)
    c.save(path)


def physics(fonts, path):
    c = Canvas(1280, 380, fonts)
    c.text((640, 30), "WHAT EACH WHEEL GETS", 26, AMBER, anchor="ma", glow=True)
    rig(c, 330, 120, 0.95)
    items = [
        (AMBER, "SPRING", "elastic, stiffness and damping from the load this wheel carries"),
        (ORANGE, "2 LOCATING ARMS", "rigid ropes that hold the wheel in place but let it rise"),
        (BLUE, "AXLE BEARING", "the wheel spins freely about its axle, nothing else"),
        (WHITE, "TRAVEL", "bump and droop range; red caps are real stop ropes"),
    ]
    y = 104
    for col, name, desc in items:
        c.box(620, y - 4, 636, y + 12, r=3, outline=col, width=2, fill=col)
        c.text((652, y - 6), name, 22, col)
        c.text((652, y + 22), desc, 18, WHITE, bold=False)
        y += 66
    c.save(path)

# Animations ---------------------------------------------------------------------------------------------
# Drawn from the tool's own motion model (lua/smarter_suspension/motion.lua via tools/motion_dump.lua), with the
# same views, enlargement factors and words as the in-game menu preview in lua/smarter_suspension/cl_fx.lua.
SCENES = [("bump", "BUMP", "DRIVING OVER A BUMP", None, 2), ("turn", "TURN", "DRIVING STRAIGHT", "HARD LEFT TURN", 5),
          ("brake", "BRAKE", "ROLLING", "HARD STOP", 5)]
MENU_BG, MENU_TXT, MENU_ON = (10, 8, 4), (255, 236, 160), (40, 32, 8)


def columns(st, axis, pick):
    best = {}
    for i, s in enumerate(st):
        k = math.floor(s[axis] / 4 + 0.5)
        if k not in best or pick(s, st[best[k]]):
            best[k] = i
    return sorted(best.values(), key=lambda i: st[i][axis])


def motion_cases(*cases):
    """Runs the tool's motion model through LuaJIT; one dict per (bounce frequency, damping ratio)."""
    args = [cs if isinstance(cs, str) else "%g:%g" % cs for cs in cases]
    out = subprocess.run(["luajit", "tools/motion_dump.lua"] + args, cwd=ROOT, capture_output=True, text=True, check=True)
    data = json.loads(out.stdout)
    for case in data:
        g = case["geom"]
        st = g["stations"]
        g["side"] = columns(st, "x", lambda a, b: a["y"] > b["y"])  # near (right) side
        g["rear"] = columns(st, "y", lambda a, b: a["x"] < b["x"])  # rearmost wheel per side
        hb = g["hull"]
        g["ground"] = min(q["z"] - q["r"] for q in st)
        g["top"] = max([hb["z1"]] + [q["z"] + 1.6 * q["r"] for q in st]) + 12
        g["ax0"] = min([hb["x0"]] + [q["x"] - q["r"] for q in st])
        g["ax1"] = max([hb["x1"]] + [q["x"] + q["r"] for q in st])
        g["ay0"] = min([hb["y0"]] + [q["y"] - 0.35 * q["r"] for q in st])
        g["ay1"] = max([hb["y1"]] + [q["y"] + 0.35 * q["r"] for q in st])
        g["front"], g["right"] = g["x1"], g["y1"]
        for kind, sc in case["scenes"].items():
            dist = 0.0
            for fr in sc["frames"]:
                dist += sc["speed"] / 60 * ((1 - 0.9 * fr["a"]) if kind == "brake" else 1)
                fr["dist"] = dist
                if kind == "bump":
                    fr["bx"] = g["x1"] - (sc["speed"] * fr["t"] - sc["lead"])
    return data


def set_loop(frames, idx):
    """Marks one pass through frames[idx] as a loop: fr["loop"] is the share of that pass's distance covered (0 at the
    first frame, 1 one step past the last), fr["loopD"] that distance. Rolling details (spokes, ground hatching, tread)
    turn a whole number of times per pass, so the GIF restarts without a jump."""
    d0 = frames[idx[0]]["dist"]
    D = frames[idx[-1]]["dist"] - d0 + (frames[idx[-1]]["dist"] - frames[idx[-2]]["dist"])
    for fr in frames:
        fr["loop"], fr["loopD"] = (fr["dist"] - d0) / D, D
    return idx


def cycles(fr, period):
    """Offset of a detail that repeats every period (world units), whole cycles per loop: 0..period."""
    if "loop" not in fr:
        return fr["dist"] % period
    n = max(1, round(fr["loopD"] / period))
    return (fr["loop"] * n % 1) * period


def bump_at(s, height, length):
    if s <= 0 or s >= length:
        return 0.0
    return height * 0.5 * (1 - math.cos(2 * math.pi / length * s))


def mix(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def coil(c, ax, ay, bx, by, wd, turns, col, width):
    dx, dy = bx - ax, by - ay
    ln = math.hypot(dx, dy) or 1.0
    nx, ny = -dy / ln * wd, dx / ln * wd
    pts = [(ax, ay)]
    for i in range(1, turns * 2 + 1):
        u = i / (turns * 2)
        side = 0 if i == turns * 2 else (1 if i % 2 == 0 else -1)
        pts.append((ax + dx * u + nx * side, ay + dy * u + ny * side))
    c.line(pts, col, width, glow=True)


def chevrons(c, x, y, sz, sgn, col, lw):
    for k in range(2):
        ox = x + k * sz * 0.9 * sgn
        c.line([(ox - sz * 0.6 * sgn, y - sz * 0.6), (ox, y), (ox - sz * 0.6 * sgn, y + sz * 0.6)], col, lw, glow=True)


class View:
    """Real proportions (hull box, wheel sizes and heights from the model); only motion is enlarged. pos() maps a
    position across the view and a height from the weight to the screen; T() turns the picture about the wheel line
    when the vehicle rolls over (same as cl_fx.lua)."""

    def __init__(self, g, X, Y, W, H, a0, a1, pivot, tip):
        self.ground = g["ground"]
        self.s = min(W * 0.84 / max(1, a1 - a0), (H - 44) / max(1, g["top"] - self.ground))
        self.cx = X + W / 2 - (a0 + a1) / 2 * self.s
        self.gy = Y + H - 16
        self.px, self.py = self.pos(pivot, self.ground)
        psi = min(tip, 1.0)
        self.c, self.sn = math.cos(psi), math.sin(psi)

    def pos(self, a, z):
        return self.cx + a * self.s, self.gy - (z - self.ground) * self.s

    def T(self, x, y):
        dx, dy = x - self.px, y - self.py
        return self.px + dx * self.c - dy * self.sn, self.py + dx * self.sn + dy * self.c


def hull_view(c, v, a0, a1, z0, z1, d0, d1, lw):
    lx, ty = v.pos(a0, z1)
    rx, by = v.pos(a1, z0)
    c.poly([(lx, ty), (rx, ty), (rx, by), (lx, by)], AMBER_DARK, lw * 0.7)
    pts = [v.T(lx, ty - d0), v.T(rx, ty - d1), v.T(rx, by - d1), v.T(lx, by - d0)]
    c.poly(pts, AMBER, lw, fill=(44, 35, 11))
    n = 9
    for i in range(1, n):  # armour panel seams
        u = i / n
        top = (pts[0][0] + (pts[1][0] - pts[0][0]) * u, pts[0][1] + (pts[1][1] - pts[0][1]) * u)
        bot = (pts[3][0] + (pts[2][0] - pts[3][0]) * u, pts[3][1] + (pts[2][1] - pts[3][1]) * u)
        c.line([(top[0] + (bot[0] - top[0]) * 0.12, top[1] + (bot[1] - top[1]) * 0.12),
                (top[0] + (bot[0] - top[0]) * 0.88, top[1] + (bot[1] - top[1]) * 0.88)], AMBER_DARK, lw * 0.5)


def strut(c, v, hx, hy, ax, ay, comp, E, rest, wd, lw):
    a, b = v.T(hx, hy)
    p, q = v.T(ax, ay)
    coil(c, a, b, p, q, max(3, wd), 6, mix(AMBER, RED, comp * E / rest * 1.6), lw)


def draw_side(c, case, kind, fr, E, X, Y, W, H, lw=2.0):
    g, sc, st = case["geom"], case["scenes"][kind], case["geom"]["stations"]
    v = View(g, X, Y, W, H, g["ax0"], g["ax1"], g["front"], fr["tip"])
    k = v.s * E
    gy = v.gy
    road = []
    for i in range(121):
        sx = X + 4 + (W - 8) * i / 120
        u = bump_at((sx - v.cx) / v.s - fr["bx"], sc["bump"], sc["bumpLen"]) if "bx" in fr else 0.0
        road.append((sx, gy - u * k))
    c.line(road, AMBER, lw, glow=True)
    hx = X + 12 - cycles(fr, 16 / v.s) * v.s
    while hx < X + W - 6:
        if hx > X + 8:
            c.line([(hx, gy + 5), (hx - 5, gy + 11)], AMBER_DARK, lw * 0.6)
        hx += 16
    hb = g["hull"]
    hull_view(c, v, hb["x0"], hb["x1"], hb["z0"], hb["z1"], (fr["z"] + hb["x0"] * fr["th"]) * k,
              (fr["z"] + hb["x1"] * fr["th"]) * k, lw)
    for i in g["side"]:
        p = st[i]
        R = p["r"] * v.s
        sx, sy = v.pos(p["x"], p["z"])
        wy = sy - fr["u"][i] * k
        ax, ay = v.pos(p["x"], p["z"] + 1.3 * p["r"])
        ay -= (fr["z"] + p["x"] * fr["th"] + p["y"] * fr["ph"]) * k
        x, y = v.T(sx, wy)
        c.circle(x, y, R, AMBER, lw * 1.4, fill=BOX, glow=True)
        c.circle(x, y, R * 0.74, AMBER_DIM, lw * 0.6)
        spin = cycles(fr, p["r"] * 2.094) / p["r"]  # 3 spokes: the picture repeats every third of a turn
        for q in range(3):
            a = -spin + q * 2.094
            c.line([(x, y), (x + math.cos(a) * R * 0.7, y + math.sin(a) * R * 0.7)], AMBER, lw)
        c.circle(x, y, max(2, R * 0.2), BLUE, lw)
        strut(c, v, sx, wy, ax, ay, fr["comp"][i], E, 1.3 * p["r"], R * 0.3, lw)


def draw_rear(c, case, fr, E, X, Y, W, H, lw=2.0):
    g, st = case["geom"], case["geom"]["stations"]
    v = View(g, X, Y, W, H, g["ay0"], g["ay1"], g["right"], fr["tip"])
    k = v.s * E
    c.line([(X + 4, v.gy), (X + W - 4, v.gy)], AMBER, lw, glow=True)
    hb = g["hull"]
    hull_view(c, v, hb["y0"], hb["y1"], hb["z0"], hb["z1"], (fr["z"] + hb["y0"] * fr["ph"]) * k,
              (fr["z"] + hb["y1"] * fr["ph"]) * k, lw)
    for i in g["rear"]:
        p = st[i]
        R = p["r"] * v.s
        tw = max(6, 0.6 * R)
        sx, sy = v.pos(p["y"], p["z"])
        corners = [v.T(sx - tw / 2, sy - R), v.T(sx + tw / 2, sy - R), v.T(sx + tw / 2, sy + R), v.T(sx - tw / 2, sy + R)]
        c.poly(corners, AMBER, lw * 1.2, fill=BOX)
        step = max(4, R * 0.4)
        ty = sy - R + cycles(fr, step / v.s) * v.s
        while ty < sy + R - 3:
            if ty > sy - R + 3:
                c.line([v.T(sx - tw / 2 + 4, ty), v.T(sx + tw / 2 - 4, ty)], AMBER_DIM, lw * 0.5)
            ty += step
        ax, ay = v.pos(p["y"], p["z"] + 1.6 * p["r"])  # seen from behind the spring stands on the tyre's top
        ay -= (fr["z"] + p["x"] * fr["th"] + p["y"] * fr["ph"]) * k
        strut(c, v, sx, sy - R, ax, ay, fr["comp"][i], E, 0.6 * p["r"], tw * 0.4, lw)
    if fr["a"] > 0.02:  # turning left: the hull goes left, its weight swings right
        chevrons(c, X + 22, Y + 46, 11, -1, mix(BOX, AMBER, fr["a"]), lw)


def draw_scene(c, case, si, fr, X, Y, W, H, lw=2.0, caption=16):
    kind, _, idle, active, E = SCENES[si]
    c.box(X, Y, X + W, Y + H, r=6, outline=AMBER_DARK, width=1, fill=None)
    if kind == "turn":
        draw_rear(c, case, fr, E, X, Y, W, H, lw)
    else:
        draw_side(c, case, kind, fr, E, X, Y, W, H, lw)
    live = active and fr["a"] > 0.05
    rolling = fr["tip"] > 0.03
    c.text((X + 10, Y + 8), "ROLLING OVER" if rolling else (active if live else idle), caption,
           RED if rolling else (AMBER if live else MENU_TXT), glow=live or rolling)
    c.text((X + W - 10, Y + 8), "MOTION x%d" % E, caption, MENU_TXT, anchor="ra")


def readout(case, si):
    m, w = case["metrics"], case["words"]
    tips = m["tips"]
    return [("SPRINGS", "%.1f Hz" % m["freq"], w["freq"], True),
            ("SETTLES", "%.1f s" % m["settle"], w["bounce"], si == 0),
            ("LEAN", "--" if tips else "%.1f°" % m["lean"], w["lean"], si == 1),
            ("DIVE", "--" if tips else "%.1f°" % m["dive"], w["dive"], si == 2),
            ("TIPS AT", "%.1f g" % m["tip"], w["tip"], si != 0 and m["tip"] < 1)]


def draw_rows(c, case, si, X, Y, W, row=28, size=18):
    for label, num, word, on in readout(case, si):
        c.box(X, Y, X + W, Y + row - 4, r=4, outline=AMBER_DARK if on else MENU_BG, width=1, fill=MENU_ON if on else MENU_BG)
        if on:
            c.box(X, Y + 4, X + 3, Y + row - 8, r=1, outline=AMBER, width=1, fill=AMBER)
        cy = Y + (row - 4) / 2
        c.text((X + 12, cy), label, size, MENU_TXT, anchor="lm")
        c.text((X + 112, cy), num, size, AMBER, anchor="lm")
        c.text((X + W - 10, cy), word, size, RED if word in ("TIPS OVER", "TOPPLES", "RISKY") else AMBER, anchor="rm")
        Y += row


def timeline(case, step):
    """(scene index, frame index, duration ms) for one pass through every scene, each scene a seamless loop. A scene
    that ends rolled over rewinds to its start at triple speed, so it never jumps back upright."""
    out = []
    for si, scene in enumerate(SCENES):
        frames = case["scenes"][scene[0]]["frames"]
        idx = set_loop(frames, list(range(0, len(frames), step)))
        if frames[idx[-1]]["tip"] > 0.03:
            idx = idx + idx[-2:0:-3]
        out += [(si, fi, int(1000 * step / 60)) for fi in idx]
    return out


def save_gif(frames, durations, path, colors=128, keep=()):
    # one shared palette for every frame (no colour flicker), built from a spread of frames; keep: colours too thin to win a place in it
    picks = frames[:: max(1, len(frames) // 8)][:8]
    sheet = Image.new("RGB", (frames[0].width, frames[0].height * len(picks)))
    for i, f in enumerate(picks):
        sheet.paste(f, (0, i * f.height))
    for i, k in enumerate(keep):
        for j in range(4):  # and their darker steps, for the edges
            sheet.paste(mix(k, BG0, j * 0.22), (j * 90, i * 60, j * 90 + 90, i * 60 + 60))
    pal = sheet.quantize(colors=colors, method=Image.Quantize.MEDIANCUT)
    q = [f.quantize(palette=pal, dither=Image.Dither.NONE) for f in frames]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    q[0].save(path, save_all=True, append_images=q[1:], duration=durations, loop=0, disposal=1)
    print("wrote", os.path.relpath(path, ROOT), frames[0].size, len(frames), "frames,", os.path.getsize(path) // 1024, "KB")


def preview_gif(fonts, path, case, only=None, foot="EXAMPLE TANK UNTIL YOU PICK YOURS"):
    """The tool menu's motion preview, as players see it while tuning (only = one scene index)."""
    W, TAB, ANIM, ROW, FOOT = 440, 36, 200, 30, 34
    H = TAB + 8 + ANIM + 10 + 5 * ROW + FOOT
    frames, durs = [], []
    for si, fi, ms in timeline(case, 2):
        if only is not None and si != only:
            continue
        c = Canvas(W, H, fonts, ss=2)
        c.box(0, 0, W - 1, H - 1, r=8, outline=AMBER_DIM, width=1, fill=MENU_BG)
        tw = (W - 16) / 3
        for i, scene in enumerate(SCENES):
            x = 8 + i * tw
            act = i == si
            c.box(x + 2, 6, x + tw - 2, TAB, r=5, outline=AMBER, width=1, fill=AMBER if act else MENU_BG)
            c.text((x + tw / 2, 6 + (TAB - 6) / 2), scene[1], 18, MENU_BG if act else MENU_TXT, anchor="mm")
        fr = case["scenes"][SCENES[si][0]]["frames"][fi]
        draw_scene(c, case, si, fr, 8, TAB + 8, W - 16, ANIM, lw=1.6)
        draw_rows(c, case, si, 8, TAB + 8 + ANIM + 10, W - 16, ROW)
        c.text((W / 2, H - FOOT / 2 - 2), foot, 15, MENU_TXT, anchor="mm")
        frames.append(c.render(bloom=0.16))
        durs.append(ms)
    save_gif(frames, durs, path)


def compare_gif(fonts, path, cases, names):
    """The same tank on three settings, side by side."""
    W, H, colw, gap = 1280, 530, 400, 20
    x0 = (W - 3 * colw - 2 * gap) / 2
    frames, durs = [], []
    for case in cases[1:]:  # each tank's own wheels loop over the same frames
        timeline(case, 3)
    for si, fi, ms in timeline(cases[0], 3):
        c = Canvas(W, H, fonts, ss=2)
        c.text((W / 2, 22), "SAME TANK, THREE SETTINGS", 24, AMBER, anchor="ma", glow=True)
        for j, case in enumerate(cases):
            X = x0 + j * (colw + gap)
            c.text((X + 4, 66), names[j], 22, AMBER, glow=j == 1)
            c.text((X + colw - 4, 70), "%.1f Hz   DAMPING %.2f" % (case["frequency"], case["zeta"]), 16, MENU_TXT, anchor="ra")
            frames_k = case["scenes"][SCENES[si][0]]["frames"]
            draw_scene(c, case, si, frames_k[min(fi, len(frames_k) - 1)], X, 98, colw, 230, lw=1.8)
            draw_rows(c, case, si, X, 342, colw, 30)
        frames.append(c.render(bloom=0.16))
        durs.append(ms)
    save_gif(frames, durs, path)


def ride_gif(fonts, path, rec):
    """The same vehicle over the same bumps on ordinary and on optimized springs, side by side. Every position is a recording
    from a dedicated server (tools/ride_recording.json), drawn at true scale. Only the turning of the spokes is not recorded."""
    W, H, PW, PH, TOP, CH = 1280, 500, 610, 206, 92, 130
    tick, ground, R = rec["tick"], rec["ground"], rec["radius"]
    zoom = PW / 372.0  # pixels a unit
    n = min(len(r["frames"]) for r in rec["rides"])
    limit = 5 * math.ceil(max(abs(f[2]) for r in rec["rides"] for f in r["frames"][:n]) / 5)
    colors = ((255, 104, 24), AMBER)

    def height(y):
        i = (y - ground["from"]) / ground["step"]
        k = int(math.floor(i))
        z = ground["z"]
        if k < 0 or k + 1 >= len(z):
            return z[0 if k < 0 else -1]
        return z[k] + (z[k + 1] - z[k]) * (i - k)

    floor = min(ground["z"])
    cx0, cx1, cy = 74, W - 26, TOP + PH + 34 + CH / 2
    frames, durs = [], []
    t, step = 0.0, 0.045
    while t / tick < n - 1:
        i = int(t / tick)
        c = Canvas(W, H, fonts, ss=2)
        c.text((W / 2, 14), rec["title"], 26, AMBER, anchor="ma", glow=True)
        for j, r in enumerate(rec["rides"]):
            X, f = 20 + j * (PW + 20), r["frames"][i]
            y, z, pitch, wheels = f
            c.text((X + 4, 58), r["name"], 24, colors[j], glow=j == 1)
            c.text((X + PW - 4, 60), "HULL TURNS %.0f DEG/S" % r["rate"], 20, colors[j], anchor="ra")
            c.box(X, TOP, X + PW, TOP + PH, r=6, outline=AMBER_DARK, width=1, fill=None)
            gy = TOP + PH - 34
            sx = lambda u: X + PW / 2 + (u - y) * zoom
            sz = lambda v: gy - (v - floor) * zoom
            road = [(X + 2 + q * 4, sz(height(y + (2 + q * 4 - PW / 2) / zoom))) for q in range(int((PW - 4) / 4) + 1)]
            c.poly(road + [(X + PW - 2, TOP + PH - 2), (X + 2, TOP + PH - 2)], AMBER_DARK, 1, fill=(30, 24, 9))
            c.line(road, AMBER, 2, glow=True)
            a = math.radians(pitch)
            ca, sa = math.cos(a), math.sin(a)
            turn = lambda u, v: (sx(y + u * ca - v * sa), sz(z + u * sa + v * ca))
            h = rec["hull"]
            # where the hull points: a gun fixed to it swings like this
            c.line([turn(h[1], 0), turn(h[1] + (PW / 2 - 8) / zoom - h[1], 0)], mix(BOX, colors[j], 0.55), 1.4)
            end = turn((PW / 2 - 10) / zoom, 0)
            c.circle(end[0], max(TOP + 8, min(TOP + PH - 8, end[1])), 5, colors[j], 2, fill=colors[j])
            for dy, dz in wheels:
                wx, wz = sx(y + dy), sz(z + dz)
                c.circle(wx, wz, R * zoom, colors[j], 2.4, fill=BOX, glow=True)
                spin = (y + dy) / R
                for q in range(3):
                    b = spin + q * 2.094
                    c.line([(wx, wz), (wx + math.cos(b) * R * zoom * 0.72, wz + math.sin(b) * R * zoom * 0.72)], AMBER_DIM, 1.6)
            c.poly([turn(h[0], h[2]), turn(h[1], h[2]), turn(h[1], h[3]), turn(h[0], h[3])], colors[j], 2.2, fill=(44, 35, 11))
            c.text((X + PW / 2, TOP + PH - 7), "WHEELS IN THE AIR %d%% OF THE WAY" % r["air"], 17, colors[j], anchor="mb")
        # both hulls' pitch so far, on one scale
        c.text((26, TOP + PH + 10), "HOW FAR EACH HULL TIPS, NOSE UP OR DOWN", 17, MENU_TXT)
        c.box(20, TOP + PH + 34, W - 20, TOP + PH + 34 + CH, r=6, outline=AMBER_DARK, width=1, fill=None)
        c.line([(cx0, cy), (cx1, cy)], AMBER_DARK, 1)
        for v in (limit, -limit):
            c.text((cx0 - 10, cy - v / limit * (CH / 2 - 14)), "%+d\u00b0" % v, 16, MENU_TXT, anchor="rm")
        for j, r in enumerate(rec["rides"]):
            pts = [(cx0 + (cx1 - cx0) * q / (n - 1), cy - r["frames"][q][2] / limit * (CH / 2 - 14)) for q in range(0, i + 1, 2)]
            if len(pts) > 1:
                c.line(pts, colors[j], 2.8 if j else 2.2, glow=j == 1)
        c.text((W / 2, H - 8), rec["foot"], 16, MENU_TXT, anchor="mb")
        frames.append(c.render(bloom=0.16))
        durs.append(40 if len(frames) % 2 else 50)
        t += step
    durs[-1] = 1200
    save_gif(frames, durs, path, keep=colors)


def banner_gif(fonts, path, case):
    """The README hero: the banner with a tank rolling over a bump on the default settings."""
    sc = case["scenes"]["bump"]["frames"]
    frames, durs = [], []
    for fi in set_loop(sc, list(range(0, len(sc), 2))):
        c = Canvas(1280, 420, fonts, ss=2)
        c.text((80, 92), "SMARTER", 34, glow=True)
        c.text((76, 128), "SUSPENSION", 92, glow=True)
        c.line([(80, 248), (640, 248)], (160, 128, 40), 2)
        c.text((80, 270), "A Garry's Mod tool. Bring your wheels or let it make them:", 24, WHITE, bold=False)
        c.text((80, 304), "a level, damped suspension from your contraption's real masses.", 24, WHITE, bold=False)
        x = 80
        for tag in ("4 CONSTRAINTS PER WHEEL", "ADVDUPE2 SAFE", "NO CONTENT NEEDED"):
            tw = c.tw(tag, 15)
            c.box(x, 350, x + tw + 26, 380, r=6, outline=AMBER, width=2)
            c.text((x + 13, 365), tag, 15, AMBER, anchor="lm")
            x += tw + 40
        draw_scene(c, case, 0, sc[fi], 806, 66, 430, 290, lw=2.2, caption=16)
        c.brackets(798, 58, 1244, 364, L=22, col=WHITE, width=3)
        frames.append(c.render(bloom=0.2))
        durs.append(33)
    save_gif(frames, durs, path)


def icon_gif(fonts, path, case):
    """Workshop preview: big title, readable as a small browse thumbnail, over the tank rolling over a bump.
    Steam rejects preview files over about 1 MB, so it keeps every third frame and a small palette."""
    sc = case["scenes"]["bump"]["frames"]
    frames, durs = [], []
    for fi in set_loop(sc, list(range(0, len(sc), 3))):
        c = Canvas(512, 512, fonts, ss=2)
        c.text((256, 26), "SMARTER", 40, glow=True, anchor="ma")
        c.text((256, 66), "SUSPENSION", 76, glow=True, anchor="ma")
        draw_scene(c, case, 0, sc[fi], 22, 178, 468, 250, lw=2.6, caption=14)
        c.brackets(14, 168, 498, 440, L=24, col=WHITE, width=3)
        c.text((256, 462), "TANKS  ·  CARS  ·  ANY WHEELS", 24, WHITE, anchor="ma")
        frames.append(c.render(bloom=0.2))
        durs.append(50)
    save_gif(frames, durs, path, colors=48)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fonts", default=os.path.join(os.environ.get("WINDIR", "C:/Windows"), "Fonts"))
    a = ap.parse_args()
    img = os.path.join(ROOT, "docs", "images")
    logo(a.fonts, os.path.join(img, "logo.png"), "PNG")
    banner(a.fonts, os.path.join(img, "banner.png"))
    steps(a.fonts, os.path.join(img, "steps.png"))
    install(a.fonts, os.path.join(img, "install.png"))
    physics(a.fonts, os.path.join(img, "physics.png"))
    soft, medium, firm, weird = motion_cases((1.5, 0.3), (3.0, 0.45), (4.5, 0.45), "weird")
    banner_gif(a.fonts, os.path.join(img, "banner.gif"), medium)
    icon_gif(a.fonts, os.path.join(img, "workshop_icon.gif"), medium)
    preview_gif(a.fonts, os.path.join(img, "motion-preview.gif"), medium)
    compare_gif(a.fonts, os.path.join(img, "compare.gif"), [soft, medium, firm], ["SOFT", "DEFAULT", "FIRM"])
    preview_gif(a.fonts, os.path.join(img, "weird-wheels.gif"), weird, only=1,
                foot="BIG WHEELS, CLOSE TOGETHER, WEIGHT UP HIGH")
    with open(os.path.join(ROOT, "tools", "ride_recording.json")) as f:
        ride_gif(a.fonts, os.path.join(img, "ride.gif"), json.load(f))


if __name__ == "__main__":
    main()
