"""Draw the CurseForge avatar: curseforge/logo.png, 400x400.

Rising bars with an arrow and "+1", in the addon's blue and gold. Drawn
from scratch, so there's nothing copyrighted in it.

    python tools/make_logo.py
"""
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "curseforge", "logo.png")
S = 4  # draw big, shrink for smooth edges
N = 400 * S


def font(size):
    for p in ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"]:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def main():
    img = Image.new("RGB", (N, N))
    px = img.load()
    # dark blue vertical gradient
    top, bot = (22, 30, 48), (10, 13, 22)
    for y in range(N):
        t = y / (N - 1)
        c = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
        for x in range(N):
            px[x, y] = c
    d = ImageDraw.Draw(img)

    # faint grid
    for k in range(1, 8):
        y = int(N * k / 8)
        d.line([(0, y), (N, y)], fill=(34, 44, 66), width=S)

    # rising bars, blue getting brighter, last one gold
    base = int(N * 0.86)
    left, gap, w = int(N * 0.12), int(N * 0.035), int(N * 0.13)
    heights = [0.16, 0.26, 0.38, 0.52]
    colors = [(40, 90, 160), (52, 120, 205), (70, 150, 235), (255, 200, 40)]
    tops = []
    for i, (h, col) in enumerate(zip(heights, colors)):
        x0 = left + i * (w + gap)
        y0 = base - int(N * h)
        d.rounded_rectangle([x0, y0, x0 + w, base], radius=6 * S, fill=col)
        tops.append((x0 + w // 2, y0))

    # arrow over the bars, with a soft glow
    glow = Image.new("L", (N, N), 0)
    gd = ImageDraw.Draw(glow)
    pts = [(tops[0][0], tops[0][1] - 40 * S)] + [(x, y - 40 * S) for x, y in tops[1:]]
    tip = (int(N * 0.84), int(N * 0.16))
    path = pts + [tip]
    gd.line(path, fill=255, width=26 * S, joint="curve")
    glow = glow.filter(ImageFilter.GaussianBlur(14 * S))
    img.paste(Image.new("RGB", (N, N), (255, 210, 80)), (0, 0), glow.point(lambda v: int(v * 0.45)))
    d = ImageDraw.Draw(img)
    d.line(path, fill=(255, 220, 90), width=14 * S, joint="curve")
    # arrow head pointing along the last segment
    import math
    (ax, ay), (bx, by) = path[-2], path[-1]
    ang = math.atan2(by - ay, bx - ax)
    L, Wd = 46 * S, 30 * S
    head = [
        (bx + math.cos(ang) * 18 * S, by + math.sin(ang) * 18 * S),
        (bx - math.cos(ang) * L + math.cos(ang + math.pi / 2) * Wd, by - math.sin(ang) * L + math.sin(ang + math.pi / 2) * Wd),
        (bx - math.cos(ang) * L - math.cos(ang + math.pi / 2) * Wd, by - math.sin(ang) * L - math.sin(ang + math.pi / 2) * Wd),
    ]
    d.polygon(head, fill=(255, 220, 90))

    # "+1" top left
    f = font(92 * S)
    d.text((int(N * 0.09), int(N * 0.07)), "+1", font=f, fill=(255, 255, 255))

    img = img.resize((400, 400), Image.LANCZOS)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    img.save(OUT, "PNG", optimize=True)
    print(OUT)


if __name__ == "__main__":
    main()
