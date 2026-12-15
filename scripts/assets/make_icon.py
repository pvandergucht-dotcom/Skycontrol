"""Generates the SkyControl app icon (1024x1024 PNG) — a stylised compass rose
with a light aircraft over a dusk-blue sky, plus the Belgian tricolour accent.
Run: python3 scripts/assets/make_icon.py <output.png> [dark|tinted]"""
import math, sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
variant = sys.argv[2] if len(sys.argv) > 2 else "light"
img = Image.new("RGBA", (S, S))
px = img.load()
top, bottom = ((14, 42, 96), (54, 132, 214)) if variant == "light" else ((6, 10, 24), (18, 40, 78))
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    for x in range(S):
        px[x, y] = c + (255,)

d = ImageDraw.Draw(img, "RGBA")
cx, cy = S / 2, S / 2 + 20
# Compass ring
for r, w, a in [(370, 10, 200), (300, 4, 120)]:
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(255, 255, 255, a), width=w)
# Tick marks
for i in range(72):
    ang = math.radians(i * 5)
    r1 = 370 - (44 if i % 18 == 0 else 26 if i % 6 == 0 else 14)
    x1, y1 = cx + r1 * math.sin(ang), cy - r1 * math.cos(ang)
    x2, y2 = cx + 370 * math.sin(ang), cy - 370 * math.cos(ang)
    d.line([x1, y1, x2, y2], fill=(255, 255, 255, 220 if i % 18 == 0 else 140), width=8 if i % 18 == 0 else 4)
# North pointer in Belgian colours (black, yellow, red)
def wedge(angle_deg, color, length=300, half=34):
    a = math.radians(angle_deg)
    tip = (cx + length * math.sin(a), cy - length * math.cos(a))
    l = (cx + half * math.sin(a - math.pi / 2), cy - half * math.cos(a - math.pi / 2))
    r = (cx + half * math.sin(a + math.pi / 2), cy - half * math.cos(a + math.pi / 2))
    d.polygon([tip, l, (cx, cy), r], fill=color)
wedge(0, (237, 41, 57, 255))
wedge(180, (255, 255, 255, 90), length=240)
# Light aircraft silhouette (top view) heading north-east
def aircraft(scale=1.0, rot=35):
    pts_fus = [(0, -265), (18, -255), (36, -215), (40, -120), (34, 40), (16, 215), (-16, 215), (-34, 40), (-40, -120), (-36, -215), (-18, -255)]
    pts_wing = [(-330, -150), (-40, -165), (40, -165), (330, -150), (330, -95), (40, -80), (-40, -80), (-330, -95)]
    pts_tail = [(-125, 165), (125, 165), (125, 205), (16, 215), (-16, 215), (-125, 205)]
    a = math.radians(rot)
    def tr(p):
        x, y = p[0] * scale, p[1] * scale
        return (cx + x * math.cos(a) - y * math.sin(a), cy - 10 + x * math.sin(a) + y * math.cos(a))
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    for poly in (pts_wing, pts_tail, pts_fus):
        sd.polygon([(x + 14, y + 18) for x, y in map(tr, poly)], fill=(0, 0, 30, 110))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14)))
    for poly in (pts_wing, pts_tail, pts_fus):
        d.polygon(list(map(tr, poly)), fill=(255, 255, 255, 255))
    # Belgian tricolour band on the wing
    for i, col in enumerate([(20, 20, 20, 255), (253, 218, 36, 255), (237, 41, 57, 255)]):
        band = [(-330 + i * 28, -150), (-302 + i * 28, -151), (-302 + i * 28, -95), (-330 + i * 28, -95)]
        d.polygon(list(map(tr, band)), fill=col)
aircraft(0.92, 40)
out = sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png"
img.convert("RGB").save(out, "PNG")
print("wrote", out)
