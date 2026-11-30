#!/usr/bin/env python3
"""Bereitet die KI-generierten Rohbilder (Tools/generate_image.py) als Spieltexturen auf.

Aufruf:
    python3 Tools/process_textures.py <rohordner>

Erwartet im Rohordner die Dateien aus dem Abschlussbericht (sky_a.jpg, sky_b.jpg, planet.jpg,
asteroid.jpg, hull.jpg, floor.jpg, wall.jpg, darkmetal.jpg, crate.jpg, hatch.jpg, coin.jpg,
fabric.jpg) und schreibt nach App/Rendering/Textures bzw. App/Hub/Textures:
  * kachelbare Albedo-Texturen (Versatz-Überblendung → nahtlos in U und V),
  * Normal-Maps, abgeleitet aus der Helligkeit als Höhenkarte (Sobel mit Wrap-around),
  * ein nahtloses 2:1-Himmelspanorama aus zwei Bildern,
  * eine nahtlose Planetenkarte mit beruhigten Polen.
Benötigt PIL (System-Python, nicht mit `-I` starten).
"""
import os
import sys

from PIL import Image, ImageChops, ImageEnhance, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RENDER_OUT = os.path.join(ROOT, "App", "Rendering", "Textures")
HUB_OUT = os.path.join(ROOT, "App", "Hub", "Textures")


def ramp_mask(width, height, ramp_x, ramp_y, junctions_x=None):
    """Gewicht 1 im Inneren, 0 an den Kanten (bzw. an den angegebenen X-Fugen)."""
    junctions_x = junctions_x if junctions_x is not None else [0, width]
    mask = Image.new("L", (width, height))
    px = mask.load()
    for y in range(height):
        wy = 1.0 if ramp_y == 0 else min(1.0, min(y, height - 1 - y) / ramp_y)
        for x in range(width):
            dx = min(abs(x - j) for j in junctions_x)
            wx = 1.0 if ramp_x == 0 else min(1.0, dx / ramp_x)
            w = min(wx, wy)
            w = w * w * (3 - 2 * w)  # smoothstep gegen sichtbare Knicke
            px[x, y] = int(w * 255)
    return mask


def make_seamless(img, ramp=0.22):
    """Klassische Versatz-Überblendung: Bild um die halbe Größe verschoben darüberlegen,
    Gewicht zum Rand hin auf die verschobene Kopie (deren Mitte dort liegt) verlagern."""
    w, h = img.size
    shifted = ImageChops.offset(img, w // 2, h // 2)
    mask = ramp_mask(w, h, int(w * ramp), int(h * ramp))
    return Image.composite(img, shifted, mask)


def normal_map(img, strength=2.0, blur=1.0):
    """Helligkeit als Höhe → Tangentenraum-Normalen (Sobel, Ränder wickeln um)."""
    gray = img.convert("L")
    if blur:
        gray = gray.filter(ImageFilter.GaussianBlur(blur))
    w, h = gray.size
    src = gray.load()
    out = Image.new("RGB", (w, h))
    dst = out.load()
    for y in range(h):
        ym, yp = (y - 1) % h, (y + 1) % h
        for x in range(w):
            xm, xp = (x - 1) % w, (x + 1) % w
            dx = (src[xp, ym] + 2 * src[xp, y] + src[xp, yp]) - (src[xm, ym] + 2 * src[xm, y] + src[xm, yp])
            dy = (src[xm, yp] + 2 * src[x, yp] + src[xp, yp]) - (src[xm, ym] + 2 * src[x, ym] + src[xp, ym])
            nx = -dx / 255.0 * strength
            ny = dy / 255.0 * strength  # Bild-Y zeigt nach unten, Tangenten-V nach oben
            nz = 1.0
            inv = (nx * nx + ny * ny + nz * nz) ** -0.5
            dst[x, y] = (int((nx * inv * 0.5 + 0.5) * 255),
                         int((ny * inv * 0.5 + 0.5) * 255),
                         int((nz * inv * 0.5 + 0.5) * 255))
    return out


def calm_poles(img, band=0.1):
    """Ober- und Unterrand zur Zeilenmitte hin glätten – vermeidet Wirbel an den Polen."""
    w, h = img.size
    b = int(h * band)
    out = img.copy()
    for rows in (range(0, b), range(h - b, h)):
        for y in rows:
            dist = y if y < b else h - 1 - y
            t = 1.0 - dist / b  # 1 direkt am Pol
            row = img.crop((0, y, w, y + 1))
            avg = row.resize((1, 1), Image.BOX).resize((w, 1))
            out.paste(Image.blend(row, avg, t * t), (0, y))
    return out


def draw_stars(img, seed, count=7000):
    """Zeichnet scharfe Sterne (mit Halo bei hellen Sternen) in ein equirectangulares Bild.
    Dichte ∝ cos(Breite), damit sich an den Polen keine Sterne stauen."""
    import math
    import random
    from PIL import ImageDraw
    rng = random.Random(seed)
    w, h = img.size
    glow = Image.new("RGB", (w, h))
    gd = ImageDraw.Draw(glow)
    sharp = ImageDraw.Draw(img)
    tints = [(255, 255, 255), (210, 225, 255), (255, 225, 200), (235, 210, 255)]
    placed = 0
    while placed < count:
        y = rng.uniform(0, h)
        lat = (y / h - 0.5) * math.pi
        if rng.random() > math.cos(lat):
            continue
        x = rng.uniform(0, w)
        placed += 1
        b = rng.random() ** 3  # meist schwach, wenige hell
        tint = rng.choice(tints)
        col = tuple(int(c * (0.35 + 0.65 * b)) for c in tint)
        r = 0.6 + b * 1.6
        sharp.ellipse((x - r, y - r, x + r, y + r), fill=col)
        if b > 0.75:
            g = 1.5 + b * 3
            gc = tuple(int(c * 0.3 * b) for c in tint)
            gd.ellipse((x - g, y - g, x + g, y + g), fill=gc)
            if b > 0.85:  # Lichtkreuz für die hellsten Sterne
                L = 6 + b * 8
                gd.line((x - L, y, x + L, y), fill=gc, width=1)
                gd.line((x, y - L, x, y + L), fill=gc, width=1)
    glow = glow.filter(ImageFilter.GaussianBlur(1.5))
    return ImageChops.add(img, glow)


def save(img, folder, name, quality=86):
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, name)
    img.convert("RGB").save(path, "JPEG", quality=quality, optimize=True, progressive=False)
    print(f"{os.path.relpath(path, ROOT)}  {img.size[0]}×{img.size[1]}  {os.path.getsize(path) // 1024} KB")


def load(raw, name):
    return Image.open(os.path.join(raw, name)).convert("RGB")


def main(raw):
    # Himmel: zwei Nebelbilder nebeneinander, beide Fugen (Mitte + Wrap) überblendet.
    a, b = load(raw, "sky_a.jpg").resize((1024, 1024), Image.LANCZOS), load(raw, "sky_b.jpg").resize((1024, 1024), Image.LANCZOS)
    pano = Image.new("RGB", (2048, 1024))
    pano.paste(a, (0, 0))
    pano.paste(b, (1024, 0))
    shifted = ImageChops.offset(pano, 512, 0)
    pano = Image.composite(pano, shifted, ramp_mask(2048, 1024, 200, 0, junctions_x=[0, 1024, 2048]))
    pano = calm_poles(pano, 0.12)
    # SceneKit zeigt Blickrichtung −Z bei u = 0.75: den farbigsten Nebelkern (Mitte von sky_a,
    # x ≈ 512) dorthin rollen. Etwas mehr Farbe/Helligkeit für den violett-petrolfarbenen Look.
    pano = ImageChops.offset(pano, 1024, 0)
    pano = ImageEnhance.Color(pano).enhance(1.15)
    # Auf 4096×2048 hochskalieren (Nebel darf weich sein) und scharfe Sterne in voller
    # Auflösung darüberzeichnen – sonst werden die Sterne im Spiel zu unscharfen Klötzchen.
    pano = pano.resize((4096, 2048), Image.BICUBIC).filter(ImageFilter.GaussianBlur(1.2))
    pano = draw_stars(pano, seed=2026)
    save(pano, RENDER_OUT, "space_sky.jpg", 84)

    # Planet: horizontal nahtlos, Pole beruhigt, 2:1
    planet = load(raw, "planet.jpg").resize((1024, 512), Image.LANCZOS)
    shifted = ImageChops.offset(planet, 512, 0)
    planet = Image.composite(planet, shifted, ramp_mask(1024, 512, 120, 0))
    planet = ImageEnhance.Color(calm_poles(planet, 0.08)).enhance(1.1)
    save(planet, RENDER_OUT, "space_planet.jpg")

    # Asteroiden-Gestein
    rock = make_seamless(load(raw, "asteroid.jpg")).resize((512, 512), Image.LANCZOS)
    save(rock, RENDER_OUT, "asteroid_albedo.jpg")
    save(normal_map(rock, strength=3.0), RENDER_OUT, "asteroid_normal.jpg")

    # Rumpfpaneele (Rohbild wiederholt sich bereits 2×2 → ein Viertel ist eine Kachel)
    hull = load(raw, "hull.jpg")
    hull = make_seamless(hull.crop((0, 0, 512, 512)), ramp=0.08)
    save(hull, RENDER_OUT, "hull_albedo.jpg")
    save(normal_map(hull, strength=2.5), RENDER_OUT, "hull_normal.jpg")

    # Münze: Kreis zuschneiden, Rand bleibt auf dem Gold
    coin = load(raw, "coin.jpg")
    bbox = coin.convert("L").filter(ImageFilter.MedianFilter(5)).point(lambda v: 255 if v > 90 else 0).getbbox() or (0, 0, 1024, 1024)
    coin = coin.crop(bbox).resize((512, 512), Image.LANCZOS)
    save(coin, RENDER_OUT, "coin_face.jpg")

    # Anzugstoff: nur als Normal-Map (Steppnähte), Albedo bleibt per Material-Farbe steuerbar
    fabric = make_seamless(load(raw, "fabric.jpg")).resize((512, 512), Image.LANCZOS)
    fabric = ImageEnhance.Contrast(fabric).enhance(2.2)
    save(normal_map(fabric, strength=2.0, blur=1.5), RENDER_OUT, "suit_fabric_normal.jpg")

    # Station
    floor = make_seamless(load(raw, "floor.jpg"), ramp=0.12)
    save(floor, HUB_OUT, "station_floor.jpg")
    save(normal_map(floor.resize((512, 512), Image.LANCZOS), strength=2.5), HUB_OUT, "station_floor_normal.jpg")

    wall = make_seamless(load(raw, "wall.jpg"), ramp=0.12)
    save(wall, HUB_OUT, "station_wall.jpg")
    save(normal_map(wall.resize((512, 512), Image.LANCZOS), strength=3.0), HUB_OUT, "station_wall_normal.jpg")

    dark = make_seamless(load(raw, "darkmetal.jpg")).resize((512, 512), Image.LANCZOS)
    save(dark, HUB_OUT, "station_darkmetal.jpg")
    save(normal_map(dark, strength=2.0), HUB_OUT, "station_darkmetal_normal.jpg")

    crate = load(raw, "crate.jpg").resize((512, 512), Image.LANCZOS)
    save(crate, HUB_OUT, "station_crate.jpg")
    save(normal_map(crate, strength=2.0), HUB_OUT, "station_crate_normal.jpg")

    hatch = load(raw, "hatch.jpg").resize((512, 512), Image.LANCZOS)
    save(hatch, HUB_OUT, "station_hatch.jpg")
    save(normal_map(hatch, strength=2.0), HUB_OUT, "station_hatch_normal.jpg")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    main(sys.argv[1])
