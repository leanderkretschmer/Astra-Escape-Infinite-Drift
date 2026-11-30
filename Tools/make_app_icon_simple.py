"""Reduziertes App-Icon für Astra Escape: Infinite Drift (Hauptvariante).

Wenige, große Formen statt vieler Details: winkender Astronaut, oranger Luftschleusen-Ring,
Zielplanet im Sonnenaufgang, vier Funkelsterne. In 2048 px gezeichnet, auf 1024 px verkleinert.

Aufruf: python3 Tools/make_app_icon_simple.py App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
(benötigt Pillow)
"""
import math
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

C = 2048
OUT = sys.argv[1]


def vgrad(stops):
    col = Image.new("RGB", (1, C))
    px = col.load()
    for y in range(C):
        t = y / (C - 1)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            if p0 <= t <= p1:
                k = (t - p0) / (p1 - p0)
                k = k * k * (3 - 2 * k)
                px[0, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * k) for i in range(3))
                break
    return col.resize((C, C), Image.BILINEAR)


def radial(center, radius, c_in, c_out):
    g = Image.radial_gradient("L").resize((radius * 2, radius * 2), Image.BILINEAR)
    mask = Image.new("L", (C, C), 255)
    mask.paste(g, (int(center[0] - radius), int(center[1] - radius)))
    return Image.composite(Image.new("RGB", (C, C), c_out), Image.new("RGB", (C, C), c_in), mask)


def glow(base, draw_fn, blur, strength=1.0):
    layer = Image.new("RGB", (C, C), (0, 0, 0))
    draw_fn(ImageDraw.Draw(layer))
    layer = layer.filter(ImageFilter.GaussianBlur(blur))
    return ImageChops.add(base, Image.eval(layer, lambda v: int(v * strength)))


def sparkle(d, x, y, r, color):
    k = 0.2
    d.polygon([(x, y - r), (x + r * k, y - r * k), (x + r, y), (x + r * k, y + r * k),
               (x, y + r), (x - r * k, y + r * k), (x - r, y), (x - r * k, y - r * k)], fill=color)


# ------------------------------------------------------------- Hintergrund
img = vgrad([(0.0, (38, 22, 110)), (0.5, (120, 40, 150)), (0.75, (226, 82, 120)), (1.0, (255, 140, 96))])
img = glow(img, lambda d: d.ellipse((1024 - 620, 900 - 620, 1024 + 620, 900 + 620), fill=(150, 70, 200)), 220, 0.6)

d = ImageDraw.Draw(img)
for (x, y, r) in [(330, 360, 70), (1720, 300, 52), (1640, 1020, 40), (380, 1120, 34)]:
    img = glow(img, lambda dd, x=x, y=y, r=r: dd.ellipse((x - r, y - r, x + r, y + r), fill=(190, 170, 255)), r)
    sparkle(ImageDraw.Draw(img), x, y, r, (255, 255, 255))

# ------------------------------------------------------------- Planet
PC, PR = (1024, 2960), 1280
pmask = Image.new("L", (C, C), 0)
ImageDraw.Draw(pmask).ellipse((PC[0] - PR, PC[1] - PR, PC[0] + PR, PC[1] + PR), fill=255)
img.paste(radial((760, 1700), 1500, (120, 220, 240), (40, 70, 170)), (0, 0), pmask)
img = glow(img, lambda dd: dd.ellipse((PC[0] - PR, PC[1] - PR, PC[0] + PR, PC[1] + PR), outline=(170, 240, 255), width=40), 34)

# ------------------------------------------------------------- Ring (hinterer Teil)
RC, RX, RY, RT = (1024, 1300), 820, 270, 96
ring = Image.new("RGBA", (C, C), (0, 0, 0, 0))
rd = ImageDraw.Draw(ring)
rd.ellipse((RC[0] - RX, RC[1] - RY, RC[0] + RX, RC[1] + RY), outline=(245, 120, 40, 255), width=RT)
rd.ellipse((RC[0] - RX + 18, RC[1] - RY + 12, RC[0] + RX - 18, RC[1] + RY - 12), outline=(255, 190, 110, 255), width=16)
ring = ring.rotate(-9, resample=Image.BICUBIC, center=RC)
ring_glow = Image.new("RGB", (C, C), (0, 0, 0))
ring_glow.paste((255, 120, 40), (0, 0), ring.split()[3])
img = ImageChops.add(img, Image.eval(ring_glow.filter(ImageFilter.GaussianBlur(46)), lambda v: int(v * 0.7)))
back, front = ring.copy(), ring.copy()
back.paste((0, 0, 0, 0), (0, RC[1], C, C))
front.paste((0, 0, 0, 0), (0, 0, C, RC[1]))
img.paste(back, (0, 0), back)

# ------------------------------------------------------------- Astronaut
A = Image.new("RGBA", (C, C), (0, 0, 0, 0))
ad = ImageDraw.Draw(A)
WHITE = (248, 248, 252, 255)
GREY = (150, 156, 186, 255)
ORANGE = (246, 122, 40, 255)
DARK = (46, 44, 78, 255)
cx = 1024

# Flammen
fl = Image.new("RGB", (C, C), (0, 0, 0))
fd = ImageDraw.Draw(fl)
for dx in (-125, 125):
    for w, h, col in ((150, 430, (255, 110, 40)), (96, 300, (255, 196, 70)), (46, 160, (255, 250, 220))):
        fd.ellipse((cx + dx - w / 2, 1330, cx + dx + w / 2, 1330 + w), fill=col)
        fd.polygon([(cx + dx - w / 2, 1330 + w / 2), (cx + dx + w / 2, 1330 + w / 2), (cx + dx, 1330 + h)], fill=col)

# Jetpack hinter dem Körper
for dx in (-250, 250):
    ad.rounded_rectangle((cx + dx - 70, 960, cx + dx + 70, 1290), 64, fill=GREY)

# Arme: links locker, rechts winkt
ad.line((cx - 205, 1030, cx - 345, 1250), fill=WHITE, width=130, joint="curve")
for (x, y, r) in [(cx - 205, 1030, 72), (cx - 345, 1250, 65)]:
    ad.ellipse((x - r, y - r, x + r, y + r), fill=WHITE)
ad.ellipse((cx - 345 - 70, 1270 - 70, cx - 345 + 70, 1270 + 70), fill=ORANGE)
ad.ellipse((cx - 345 - 62, 1290 - 62, cx - 345 + 62, 1290 + 62), fill=WHITE)

ad.line((cx + 205, 1030, cx + 360, 800), fill=WHITE, width=130, joint="curve")
for (x, y, r) in [(cx + 205, 1030, 72), (cx + 360, 800, 65)]:
    ad.ellipse((x - r, y - r, x + r, y + r), fill=WHITE)
ad.ellipse((cx + 360 - 70, 780 - 70, cx + 360 + 70, 780 + 70), fill=ORANGE)
ad.rounded_rectangle((cx + 300, 560, cx + 430, 750), 64, fill=WHITE)   # Hand
ad.rounded_rectangle((cx + 410, 640, cx + 480, 700), 30, fill=WHITE)   # Daumen

# Beine
for dx, tilt in ((-98, -16), (98, 16)):
    ad.line((cx + dx, 1240, cx + dx + tilt, 1440), fill=WHITE, width=145, joint="curve")
    ad.rounded_rectangle((cx + dx + tilt - 86, 1420, cx + dx + tilt + 86, 1530), 46, fill=DARK)

# Torso + Gürtel
ad.rounded_rectangle((cx - 230, 950, cx + 230, 1320), 160, fill=WHITE)
ad.rounded_rectangle((cx - 226, 1225, cx + 226, 1275), 20, fill=ORANGE)

# Helm
HC, HR = (cx, 720), 300
ad.ellipse((HC[0] - HR, HC[1] - HR, HC[0] + HR, HC[1] + HR), fill=WHITE)

# Sanfte Schattierung: rechte untere Seite kühler
light = Image.linear_gradient("L").rotate(-45, resample=Image.BICUBIC).resize((C, C), Image.BILINEAR)
shade = Image.composite(Image.new("RGB", (C, C), (190, 190, 235)), Image.new("RGB", (C, C), (255, 252, 248)), light)
A = Image.merge("RGBA", (*ImageChops.multiply(A.convert("RGB"), shade).split(), A.split()[3]))

# Visier mit Sonnenaufgangs-Spiegelung und einem Glanzlicht
VB = (HC[0] - 220, HC[1] - 160, HC[0] + 220, HC[1] + 165)
vmask = Image.new("L", (C, C), 0)
ImageDraw.Draw(vmask).rounded_rectangle(VB, 155, fill=255)
visor = Image.new("RGB", (C, C))
visor.paste(vgrad([(0.0, (26, 22, 70)), (0.45, (90, 40, 140)), (0.75, (245, 110, 120)), (1.0, (255, 180, 120))]).resize((C, VB[3] - VB[1])), (0, VB[1]))
A.paste(visor, (0, 0), vmask)
hl = Image.new("RGBA", (C, C), (0, 0, 0, 0))
ImageDraw.Draw(hl).arc((VB[0] + 50, VB[1] + 36, VB[2] - 50, VB[3] + 140), 200, 252, fill=(255, 255, 255, 235), width=36)
A = Image.alpha_composite(A, hl)

# Neigen, Flammen + Astronaut einsetzen
PIVOT, TILT = (cx, 1120), 12
fl = fl.rotate(TILT, resample=Image.BICUBIC, center=PIVOT)
A = A.rotate(TILT, resample=Image.BICUBIC, center=PIVOT)
img = ImageChops.add(img, Image.eval(fl.filter(ImageFilter.GaussianBlur(50)), lambda v: int(v * 0.4)))
fa = fl.convert("L").point(lambda v: 255 if v > 20 else 0).filter(ImageFilter.GaussianBlur(16))
img.paste(fl.filter(ImageFilter.GaussianBlur(8)), (0, 0), fa)
halo = Image.new("RGB", (C, C), (0, 0, 0))
halo.paste((130, 90, 210), (0, 0), A.split()[3])
img = ImageChops.add(img, Image.eval(halo.filter(ImageFilter.GaussianBlur(70)), lambda v: int(v * 0.45)))
img.paste(A, (0, 0), A)

# Vorderer Ring-Teil
img.paste(front, (0, 0), front)

# Zoom für Lesbarkeit in kleinen Größen
img = img.crop((150, 110, 150 + 1748, 110 + 1748))
img.resize((1024, 1024), Image.LANCZOS).convert("RGB").save(OUT, "PNG")
