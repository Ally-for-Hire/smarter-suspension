"""Draws the README and Workshop art for Smarter Suspension in the tool's own HL2 / HEV style.

    python tools/make_art.py            -> docs/images/*.png and dist/icon.jpg

Needs Pillow and the Trebuchet MS font (ships with Windows; pass --fonts DIR elsewhere).
Everything is drawn at 4x and downsampled so lines stay crisp.
"""
import argparse
import math
import os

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


class Canvas:
    def __init__(self, w, h, fonts):
        self.w, self.h = w, h
        self.img = Image.new("RGB", (w * SS, h * SS), BG0)
        self.d = ImageDraw.Draw(self.img)
        self.glow = Image.new("RGB", (w * SS, h * SS), (0, 0, 0))
        self.g = ImageDraw.Draw(self.glow)
        self.fonts = fonts
        for y in range(h * SS):  # soft vertical vignette
            t = max(0.0, min(1.0, 1 - abs(y / (h * SS) - 0.55) * 1.6))
            c = tuple(int(BG0[i] + (BG1[i] - BG0[i]) * t) for i in range(3))
            self.d.line([(0, y), (w * SS, y)], fill=c)

    def font(self, size, bold=True):
        name = "trebucbd.ttf" if bold else "trebuc.ttf"
        return ImageFont.truetype(os.path.join(self.fonts, name), int(size * SS))

    @staticmethod
    def p(v):
        return int(round(v * SS))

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
        tw = self.d.textlength(label, font=f) / SS
        w, h = tw + 18, size + 12
        self.box(x, cy - h / 2, x + w, cy + h / 2, r=5, outline=AMBER, width=2, fill=(0, 0, 0))
        self.text((x + w / 2, cy), label, size, AMBER, anchor="mm")
        return w

    def save(self, path, fmt="PNG", bloom=0.22, scanlines=True):
        glow = self.glow.filter(ImageFilter.GaussianBlur(self.p(8)))
        out = ImageChops.add(self.img, Image.eval(glow, lambda v: int(v * bloom)))
        if scanlines:
            sl = ImageDraw.Draw(out)
            for y in range(0, self.h * SS, self.p(3)):
                sl.line([(0, y), (self.w * SS, y)], fill=(0, 0, 0), width=1)
        out = out.resize((self.w, self.h), Image.LANCZOS)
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
    c.text((80, 270), "A Garry's Mod tool. Place your wheels, click, deploy:", 24, WHITE, bold=False)
    c.text((80, 304), "a level, damped suspension from your contraption's real masses.", 24, WHITE, bold=False)
    x = 80
    for tag in ("4 CONSTRAINTS PER WHEEL", "ADVDUPE2 SAFE", "NO CONTENT NEEDED"):
        f = c.font(15)
        tw = c.d.textlength(tag, font=f) / SS
        c.box(x, 350, x + tw + 26, 380, r=6, outline=AMBER, width=2)
        c.text((x + 13, 365), tag, 15, AMBER, anchor="lm")
        x += tw + 40
    c.save(path)


def steps(fonts, path):
    c = Canvas(1280, 340, fonts)
    c.text((640, 34), "HOW TO USE", 26, AMBER, anchor="ma", glow=True)
    cards = [
        ("1", "BASEPLATE", [("key", "RMB")], "Right click the hull or baseplate.", "Parented props are ignored."),
        ("2", "WHEELS", [("key", "LMB")], "Left click every wheel, 2 or more.", "Click again to deselect."),
        ("3", "DEPLOY", [("key", "E"), ("text", "+"), ("key", "RMB")], "Builds the suspension.", "Hold E and right click."),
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
            kw += (c.d.textlength(lab, font=f) / SS + 18 if kind == "key" else 22) + 8
        kx = x + w / 2 - kw / 2
        for kind, lab in keys:
            if kind == "key":
                kx += c.keycap(kx, 205, lab) + 8
            else:
                c.text((kx + 8, 205), lab, 22, WHITE, anchor="lm")
                kx += 30
        c.text((x + w / 2, 244), l1, 19, WHITE, anchor="ma", bold=False)
        c.text((x + w / 2, 270), l2, 17, AMBER_DIM, anchor="ma", bold=False)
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fonts", default=os.path.join(os.environ.get("WINDIR", "C:/Windows"), "Fonts"))
    a = ap.parse_args()
    img = os.path.join(ROOT, "docs", "images")
    logo(a.fonts, os.path.join(img, "logo.png"), "PNG")
    logo(a.fonts, os.path.join(ROOT, "dist", "icon.jpg"), "JPEG")
    banner(a.fonts, os.path.join(img, "banner.png"))
    steps(a.fonts, os.path.join(img, "steps.png"))
    install(a.fonts, os.path.join(img, "install.png"))
    physics(a.fonts, os.path.join(img, "physics.png"))


if __name__ == "__main__":
    main()
