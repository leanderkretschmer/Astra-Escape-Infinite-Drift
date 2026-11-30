"""Detailliertes App-Icon (alternatives Icon "AppIconDetailed") – in 2048 px gezeichnet, auf 1024 px verkleinert.

Aufruf: python3 Tools/make_app_icon_detailed.py App/Assets.xcassets/AppIconDetailed.appiconset/AppIconDetailed.png
(benötigt Pillow)"""
import math
import random
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

C = 2048
OUT = sys.argv[1]
random.seed(11)


# ---------------------------------------------------------------- Helfer
def vgrad(stops, size=(C, C)):
    """Vertikaler Verlauf mit mehreren Stopps [(0..1, (r,g,b)), ...]."""
    h = size[1]
    col = Image.new("RGB", (1, h))
    px = col.load()
    for y in range(h):
        t = y / (h - 1)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            if p0 <= t <= p1:
                k = (t - p0) / max(p1 - p0, 1e-6)
                k = k * k * (3 - 2 * k)
                px[0, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * k) for i in range(3))
                break
        else:
            px[0, y] = stops[0][1] if t < stops[0][0] else stops[-1][1]
    return col.resize(size, Image.BILINEAR)


def radial(center, radius, c_in, c_out, size=(C, C)):
    g = Image.radial_gradient("L").resize((radius * 2, radius * 2), Image.BILINEAR)
    mask = Image.new("L", size, 255)
    mask.paste(g, (int(center[0] - radius), int(center[1] - radius)))
    return Image.composite(Image.new("RGB", size, c_out), Image.new("RGB", size, c_in), mask)


def add_glow(base, draw_fn, blur, strength=1.0):
    """Additives Leuchten: zeichnet auf schwarz, weichzeichnen, addieren."""
    layer = Image.new("RGB", base.size, (0, 0, 0))
    draw_fn(ImageDraw.Draw(layer))
    layer = layer.filter(ImageFilter.GaussianBlur(blur))
    if strength != 1.0:
        layer = Image.eval(layer, lambda v: int(v * strength))
    return ImageChops.add(base, layer)


def paste_fill(base, fill, mask):
    base.paste(fill, (0, 0), mask)


def shape_mask(draw_fn, size=(C, C)):
    m = Image.new("L", size, 0)
    draw_fn(ImageDraw.Draw(m))
    return m


def sparkle(d, x, y, r, color):
    d.polygon([(x, y - r), (x + r * 0.16, y - r * 0.16), (x + r, y), (x + r * 0.16, y + r * 0.16),
               (x, y + r), (x - r * 0.16, y + r * 0.16), (x - r, y), (x - r * 0.16, y - r * 0.16)], fill=color)


# ---------------------------------------------------------------- Himmel
img = vgrad([
    (0.00, (24, 14, 72)),
    (0.38, (62, 28, 118)),
    (0.62, (150, 52, 140)),
    (0.78, (226, 92, 104)),
    (1.00, (236, 130, 100)),
])

# Nebel
neb = Image.new("RGB", (C, C), (0, 0, 0))
nd = ImageDraw.Draw(neb)
for (x, y, r, col) in [(380, 520, 520, (190, 60, 170)), (1660, 420, 480, (40, 140, 230)),
                       (1150, 1050, 560, (120, 50, 190)), (250, 1250, 420, (230, 90, 120))]:
    nd.ellipse((x - r, y - r, x + r, y + r), fill=col)
neb = neb.filter(ImageFilter.GaussianBlur(210))
img = ImageChops.add(img, Image.eval(neb, lambda v: int(v * 0.55)))

# Sterne + Funkeln
stars = Image.new("RGB", (C, C), (0, 0, 0))
sd = ImageDraw.Draw(stars)
for _ in range(420):
    x, y = random.uniform(0, C), random.uniform(0, C * 0.72)
    r = random.choice([1.5, 2, 2, 3, 4])
    v = random.randint(150, 255)
    sd.ellipse((x - r, y - r, x + r, y + r), fill=(v, v, min(255, v + 20)))
img = ImageChops.add(img, stars)
for (x, y, r) in [(300, 300, 46), (1770, 230, 38), (1500, 640, 30), (520, 980, 26), (1830, 1060, 34), (170, 760, 22)]:
    img = add_glow(img, lambda d, x=x, y=y, r=r: d.ellipse((x - r, y - r, x + r, y + r), fill=(160, 170, 255)), r * 0.9)
    sparkle(ImageDraw.Draw(img), x, y, r, (255, 255, 255))

# ---------------------------------------------------------------- Zielplanet mit Sonnenaufgang
PC, PR = (1024, 3080), 1520
planet_mask = shape_mask(lambda d: d.ellipse((PC[0] - PR, PC[1] - PR, PC[0] + PR, PC[1] + PR), fill=255))
planet = radial((700, 1560), 1700, (110, 215, 235), (24, 36, 96))
bands = Image.new("RGB", (C, C), (0, 0, 0))
bd = ImageDraw.Draw(bands)
for i, (y, h, col) in enumerate([(1640, 50, (60, 120, 170)), (1760, 80, (90, 170, 200)), (1900, 60, (50, 100, 160))]):
    bd.ellipse((-400, y, C + 400, y + h + 260), outline=col, width=h)
bands = bands.filter(ImageFilter.GaussianBlur(26))
planet = ImageChops.add(planet, Image.eval(bands, lambda v: int(v * 0.35)))
paste_fill(img, planet, planet_mask)
# Atmosphäre
img = add_glow(img, lambda d: d.ellipse((PC[0] - PR, PC[1] - PR, PC[0] + PR, PC[1] + PR), outline=(140, 230, 255), width=46), 40)
img = add_glow(img, lambda d: d.ellipse((PC[0] - PR - 40, PC[1] - PR - 40, PC[0] + PR + 40, PC[1] + PR + 40), outline=(255, 140, 170), width=90), 120, 0.45)
# Sonne geht am Horizont auf
SUN = (460, 1640)
img = add_glow(img, lambda d: d.ellipse((SUN[0] - 360, SUN[1] - 360, SUN[0] + 360, SUN[1] + 360), fill=(255, 120, 60)), 170, 0.55)
img = add_glow(img, lambda d: d.ellipse((SUN[0] - 130, SUN[1] - 130, SUN[0] + 130, SUN[1] + 130), fill=(255, 220, 150)), 60, 0.7)
img = add_glow(img, lambda d: d.ellipse((SUN[0] - 50, SUN[1] - 50, SUN[0] + 50, SUN[1] + 50), fill=(255, 255, 240)), 18)
img = add_glow(img, lambda d: d.line((SUN[0] - 700, SUN[1], SUN[0] + 900, SUN[1]), fill=(255, 200, 160), width=8), 9, 0.6)

# ---------------------------------------------------------------- Luftschleusen-Ring (perspektivisch)
RC, RX, RY, RT = (1024, 1260), 760, 250, 78
ring = Image.new("RGBA", (C, C), (0, 0, 0, 0))
rd = ImageDraw.Draw(ring)
rd.ellipse((RC[0] - RX, RC[1] - RY, RC[0] + RX, RC[1] + RY), outline=(235, 112, 36, 255), width=RT)
rd.ellipse((RC[0] - RX + 16, RC[1] - RY + 10, RC[0] + RX - 16, RC[1] + RY - 10), outline=(255, 176, 92, 255), width=14)
rd.ellipse((RC[0] - RX + RT - 12, RC[1] - RY + RT - 20, RC[0] + RX - RT + 12, RC[1] + RY - RT + 20), outline=(150, 60, 30, 255), width=12)
for i in range(10):
    a = i / 10 * 2 * math.pi + 0.2
    bx, by = RC[0] + math.cos(a) * (RX - RT / 2), RC[1] + math.sin(a) * (RY - RT / 2)
    rd.rounded_rectangle((bx - 20, by - 13, bx + 20, by + 13), 6, fill=(52, 46, 70, 255))
ring = ring.rotate(-8, resample=Image.BICUBIC, center=RC)
ring_glow = Image.new("RGB", (C, C), (0, 0, 0))
ring_glow.paste((255, 120, 40), (0, 0), ring.split()[3])
ring_glow = Image.eval(ring_glow.filter(ImageFilter.GaussianBlur(50)), lambda v: int(v * 0.8))
img = ImageChops.add(img, ring_glow)
ring_back = ring.copy()
ring_back.paste((0, 0, 0, 0), (0, RC[1], C, C))
ring_front = ring.copy()
ring_front.paste((0, 0, 0, 0), (0, 0, C, RC[1]))
img.paste(ring_back, (0, 0), ring_back)

# ---------------------------------------------------------------- Bewegungsspur
trail = Image.new("RGB", (C, C), (0, 0, 0))
td = ImageDraw.Draw(trail)
for k in range(9):
    x0 = 900 + random.uniform(-200, 220)
    y0 = 1250 + random.uniform(-80, 120)
    ln = random.uniform(260, 520)
    td.line((x0, y0, x0 - ln * 0.32, y0 + ln), fill=(255, 230, 210), width=random.choice([6, 8, 10]))
img = ImageChops.add(img, Image.eval(trail.filter(ImageFilter.GaussianBlur(14)), lambda v: int(v * 0.22)))

# ---------------------------------------------------------------- Astronaut (eigene Ebene, später geneigt)
A = Image.new("RGBA", (C, C), (0, 0, 0, 0))
ad = ImageDraw.Draw(A)
SUIT = (246, 246, 250, 255)
GREY = (120, 128, 150, 255)
ORANGE = (246, 122, 40, 255)
DARK = (40, 40, 66, 255)
GLOVE = (214, 218, 232, 255)
cx = 1024

# Jetpack-Flammen (unter allem)
flames = Image.new("RGB", (C, C), (0, 0, 0))
fd = ImageDraw.Draw(flames)
def teardrop(d, x, top, w, h, col):
    # runder Kopf an der Düse, spitz zulaufendes Ende
    d.ellipse((x - w / 2, top, x + w / 2, top + w), fill=col)
    d.polygon([(x - w / 2, top + w / 2), (x + w / 2, top + w / 2), (x, top + h)], fill=col)
for dx in (-120, 120):
    teardrop(fd, cx + dx, 1270, 150, 470, (255, 96, 40))
    teardrop(fd, cx + dx, 1275, 104, 360, (255, 170, 50))
    teardrop(fd, cx + dx, 1280, 62, 230, (255, 236, 150))
    teardrop(fd, cx + dx, 1284, 30, 120, (255, 255, 245))

# Jetpack-Tanks hinter dem Körper
for dx in (-235, 235):
    ad.rounded_rectangle((cx + dx - 62, 905, cx + dx + 62, 1240), 56, fill=GREY)
    ad.rounded_rectangle((cx + dx - 62, 1150, cx + dx + 62, 1185), 10, fill=ORANGE)
for dx in (-120, 120):
    ad.rounded_rectangle((cx + dx - 58, 1235, cx + dx + 58, 1300), 20, fill=DARK)

# Linker Arm (locker nach unten), rechter Arm winkt
ad.line((cx - 195, 975, cx - 330, 1185), fill=SUIT, width=118, joint="curve")
ad.ellipse((cx - 330 - 59, 1185 - 59, cx - 330 + 59, 1185 + 59), fill=SUIT)
ad.ellipse((cx - 195 - 66, 975 - 66, cx - 195 + 66, 975 + 66), fill=SUIT)
ad.ellipse((cx - 330 - 64, 1205 - 64, cx - 330 + 64, 1205 + 64), fill=ORANGE)
ad.ellipse((cx - 330 - 58, 1230 - 58, cx - 330 + 58, 1230 + 58), fill=GLOVE)
ad.line((cx + 195, 975, cx + 345, 760), fill=SUIT, width=118, joint="curve")
ad.ellipse((cx + 195 - 66, 975 - 66, cx + 195 + 66, 975 + 66), fill=SUIT)
ad.ellipse((cx + 345 - 59, 760 - 59, cx + 345 + 59, 760 + 59), fill=SUIT)
ad.ellipse((cx + 345 - 64, 742 - 64, cx + 345 + 64, 742 + 64), fill=ORANGE)
ad.rounded_rectangle((cx + 300, 560, cx + 420, 715), 58, fill=GLOVE)        # Handschuh (offene Hand)
for fx in (318, 352, 386):
    ad.rounded_rectangle((cx + fx - 8, 510, cx + fx + 24, 620), 16, fill=GLOVE)  # Finger
ad.rounded_rectangle((cx + 400, 610, cx + 462, 660), 25, fill=GLOVE)          # Daumen

# Beine
for dx, tilt in ((-92, -18), (92, 18)):
    ad.line((cx + dx, 1180, cx + dx + tilt, 1395), fill=SUIT, width=132, joint="curve")
    ad.rounded_rectangle((cx + dx + tilt - 80, 1360, cx + dx + tilt + 80, 1470), 44, fill=SUIT)
    ad.rounded_rectangle((cx + dx + tilt - 84, 1430, cx + dx + tilt + 84, 1488), 26, fill=DARK)
    ad.rounded_rectangle((cx + dx + tilt - 70, 1300, cx + dx + tilt + 70, 1336), 14, fill=ORANGE)

# Torso
ad.rounded_rectangle((cx - 215, 900, cx + 215, 1260), 150, fill=SUIT)
ad.rounded_rectangle((cx - 210, 1178, cx + 210, 1224), 18, fill=ORANGE)                  # Gürtel
ad.rounded_rectangle((cx - 110, 1000, cx + 110, 1130), 30, fill=DARK)                    # Brustpanel
for i, col in enumerate([(90, 230, 255, 255), (255, 170, 60, 255), (120, 255, 150, 255)]):
    ad.ellipse((cx - 72 + i * 56, 1080, cx - 40 + i * 56, 1112), fill=col)
ad.rounded_rectangle((cx - 80, 1022, cx + 80, 1058), 10, fill=(70, 200, 255, 255))

# Helm
HC, HR = (cx, 690), 270
ad.ellipse((HC[0] - HR - 30, HC[1] + 150, HC[0] + HR + 30, HC[1] + 280), fill=GREY)       # Halsring
ad.ellipse((HC[0] - HR, HC[1] - HR, HC[0] + HR, HC[1] + HR), fill=SUIT)
ad.rounded_rectangle((HC[0] + 200, HC[1] - 120, HC[0] + 262, HC[1] + 60), 28, fill=GREY)   # Seitenmodul
ad.line((HC[0] - 150, HC[1] - 230, HC[0] - 200, HC[1] - 360), fill=GREY, width=16)        # Antenne
ad.ellipse((HC[0] - 226, HC[1] - 392, HC[0] - 174, HC[1] - 340), fill=(255, 90, 80, 255))

# Licht/Schatten: warm oben links, kühl unten rechts (multipliziert)
light = Image.linear_gradient("L").rotate(-40, resample=Image.BICUBIC, expand=False).resize((C, C), Image.BILINEAR)
shade = Image.composite(Image.new("RGB", (C, C), (150, 150, 215)), Image.new("RGB", (C, C), (255, 250, 240)), light)
rgb = ImageChops.multiply(A.convert("RGB"), shade)
alpha = A.split()[3]
A = Image.merge("RGBA", (*rgb.split(), alpha))

# Visier: Spiegelung von Sonnenaufgang und Planet
VB = (HC[0] - 200, HC[1] - 150, HC[0] + 200, HC[1] + 150)
visor_mask = shape_mask(lambda d: d.rounded_rectangle(VB, 140, fill=255))
visor = vgrad([(0.0, (18, 18, 60)), (0.42, (70, 34, 120)), (0.66, (240, 110, 120)), (0.82, (255, 190, 130)), (1.0, (90, 180, 220))])
visor = visor.crop((0, 0, C, C))
vis_shift = Image.new("RGB", (C, C))
vis_shift.paste(visor.resize((C, 300)), (0, VB[1]))
A.paste(vis_shift, (0, 0), visor_mask)
vd = ImageDraw.Draw(A)
vd.rounded_rectangle(VB, 140, outline=(90, 96, 120, 255), width=18)
# Glanzlichter
hl = Image.new("RGBA", (C, C), (0, 0, 0, 0))
hd = ImageDraw.Draw(hl)
hd.arc((VB[0] + 40, VB[1] + 30, VB[2] - 40, VB[3] + 120), 200, 250, fill=(255, 255, 255, 230), width=30)
hd.ellipse((VB[0] + 70, VB[1] + 120, VB[0] + 110, VB[1] + 160), fill=(255, 255, 255, 220))
hd.ellipse((VB[2] - 120, VB[1] + 50, VB[2] - 96, VB[1] + 74), fill=(255, 255, 255, 180))
hl = hl.filter(ImageFilter.GaussianBlur(2))
A = Image.alpha_composite(A, hl)
# Helmlampe
lamp_pos = (HC[0] + 231, HC[1] - 40)
ImageDraw.Draw(A).ellipse((lamp_pos[0] - 22, lamp_pos[1] - 22, lamp_pos[0] + 22, lamp_pos[1] + 22), fill=(255, 240, 180, 255))

# Warmes Randlicht von der Sonne (links unten)
alpha = A.split()[3]
shifted = ImageChops.offset(alpha, 16, -12)
rim = ImageChops.subtract(alpha, shifted).filter(ImageFilter.GaussianBlur(4))
rim_rgb = Image.new("RGB", (C, C), (255, 150, 90))
rim_layer = Image.merge("RGBA", (*rim_rgb.split(), rim))

# Neigen und mit Flammen in das Bild setzen
PIVOT = (cx, 1080)
TILT = 14
flames = flames.rotate(TILT, resample=Image.BICUBIC, center=PIVOT)
A = A.rotate(TILT, resample=Image.BICUBIC, center=PIVOT)
rim_layer = rim_layer.rotate(TILT, resample=Image.BICUBIC, center=PIVOT)
img = ImageChops.add(img, Image.eval(flames.filter(ImageFilter.GaussianBlur(50)), lambda v: int(v * 0.45)))
flame_alpha = flames.convert("L").point(lambda v: 255 if v > 20 else 0).filter(ImageFilter.GaussianBlur(18))
img.paste(flames.filter(ImageFilter.GaussianBlur(10)), (0, 0), flame_alpha)
# weicher Schatten/Glow hinter dem Astronauten
halo = Image.new("RGB", (C, C), (0, 0, 0))
halo.paste((120, 90, 200), (0, 0), A.split()[3])
img = ImageChops.add(img, Image.eval(halo.filter(ImageFilter.GaussianBlur(60)), lambda v: int(v * 0.5)))
img.paste(A, (0, 0), A)
img.paste(rim_layer, (0, 0), rim_layer)
lamp_rot = (PIVOT[0] + (lamp_pos[0] - PIVOT[0]) * math.cos(math.radians(-TILT)) - (lamp_pos[1] - PIVOT[1]) * math.sin(math.radians(-TILT)),
            PIVOT[1] + (lamp_pos[0] - PIVOT[0]) * math.sin(math.radians(-TILT)) + (lamp_pos[1] - PIVOT[1]) * math.cos(math.radians(-TILT)))
img = add_glow(img, lambda d: d.ellipse((lamp_rot[0] - 40, lamp_rot[1] - 40, lamp_rot[0] + 40, lamp_rot[1] + 40), fill=(255, 220, 140)), 26, 0.6)

# Vorderer Ring-Teil vor dem Astronauten
img.paste(ring_front, (0, 0), ring_front)

# ---------------------------------------------------------------- Goldene Credits
def coin(base, x, y, r, rot):
    pts = [(x + r * math.cos(math.radians(60 * i + rot)), y + r * math.sin(math.radians(60 * i + rot))) for i in range(6)]
    inner = [(x + r * 0.62 * math.cos(math.radians(60 * i + rot)), y + r * 0.62 * math.sin(math.radians(60 * i + rot))) for i in range(6)]
    base = add_glow(base, lambda d: d.polygon(pts, fill=(255, 170, 40)), r * 0.7)
    d = ImageDraw.Draw(base)
    d.polygon(pts, fill=(255, 196, 64))
    d.polygon(inner, fill=(230, 140, 30))
    d.line([pts[4], pts[5], pts[0]], fill=(255, 240, 170), width=max(4, int(r * 0.12)))
    return base


img = coin(img, 360, 1130, 92, 10)
img = coin(img, 1700, 820, 70, 25)
img = coin(img, 1610, 1420, 58, 0)

# ---------------------------------------------------------------- Feinschliff: Bloom + leichte Vignette
bloom = Image.eval(img.filter(ImageFilter.GaussianBlur(36)), lambda v: max(0, v - 185) * 2)
img = ImageChops.screen(img, Image.eval(bloom, lambda v: int(v * 0.35)))
vig = radial((C // 2, C // 2), int(C * 0.78), (255, 255, 255), (170, 160, 200))
img = ImageChops.multiply(img, vig)

# Leicht hineinzoomen: Astronaut und Ring füllen das Icon, bleiben auch in 60 px gut lesbar
img = img.crop((170, 140, 170 + 1720, 140 + 1720))
img.resize((1024, 1024), Image.LANCZOS).convert("RGB").save(OUT, "PNG")
