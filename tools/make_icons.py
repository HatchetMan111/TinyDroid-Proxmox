#!/usr/bin/env python3
"""Erzeugt die PWA-/Favicon-Icons für TinyDroid-Proxmox (ohne externe Assets).

Aufruf: python3 tools/make_icons.py
Ausgabe: web/icons/icon-192.png, icon-512.png, icon-maskable-512.png,
         apple-touch-icon-180.png, favicon-32.png
Motiv: dunkelblaues Feld (#0b2a6f, Farbe der Tinydroid-Seite), weiße
Telefon-Silhouette mit Android-Kopf – bewusst eigenständig gezeichnet,
keine Upstream-Logos oder fremden Marken.
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "web" / "icons"

BG = (11, 42, 111, 255)       # #0b2a6f (Tinydroid-Seite)
BG_DARK = (8, 30, 82, 255)
PHONE = (245, 248, 255, 255)
SCREEN = (18, 51, 125, 255)
DROID = (127, 176, 255, 255)  # #7fb0ff (Fokus-Ring im Upstream-CSS)
EYE = (11, 42, 111, 255)
GREEN = (120, 220, 160, 255)


def draw_icon(size: int, *, scale: float = 1.0, rounded: bool = True) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # Hintergrund mit dezentem Verlauf (oben heller)
    for y in range(size):
        t = y / max(1, size - 1)
        c = tuple(int(BG[i] * (1 - t) + BG_DARK[i] * t) for i in range(3)) + (255,)
        d.line([(0, y), (size, y)], fill=c)

    def sc(v: float) -> float:
        return v * size * scale

    cx = size / 2

    # Telefon
    pw, ph = sc(0.42), sc(0.76)
    px0, py0 = cx - pw / 2, size / 2 - ph / 2
    d.rounded_rectangle([px0, py0, px0 + pw, py0 + ph], radius=sc(0.075), fill=PHONE)
    # Notch
    nw, nh = sc(0.14), sc(0.028)
    d.rounded_rectangle([cx - nw / 2, py0 + sc(0.035), cx + nw / 2, py0 + sc(0.035) + nh],
                        radius=nh / 2, fill=BG_DARK)
    # Bildschirm
    sw, sh = sc(0.33), sc(0.56)
    sx0, sy0 = cx - sw / 2, py0 + (ph - sh) / 2 + sc(0.012)
    d.rounded_rectangle([sx0, sy0, sx0 + sw, sy0 + sh], radius=sc(0.04), fill=SCREEN)

    # Android-Kopf auf dem Bildschirm
    hw, hh = sc(0.22), sc(0.17)
    hx, hy = cx - hw / 2, sy0 + sh / 2 - hh / 2 + sc(0.015)
    d.pieslice([hx, hy - hh * 0.15, hx + hw, hy + hh * 1.15], 180, 360, fill=DROID)
    d.rounded_rectangle([hx, hy + hh * 0.45, hx + hw, hy + hh], radius=sc(0.035), fill=DROID)
    # Fühler
    lw = max(2, int(sc(0.014)))
    for sign in (-1, 1):
        ax = cx + sign * hw * 0.28
        d.line([(ax, hy + hh * 0.02), (ax + sign * sc(0.035), hy - sc(0.05))], fill=DROID, width=lw)
    # Augen
    er = sc(0.017)
    for sign in (-1, 1):
        ex = cx + sign * hw * 0.24
        ey = hy + hh * 0.28
        d.ellipse([ex - er, ey - er, ex + er, ey + er], fill=EYE)
    # Home-Punkt
    hr = sc(0.018)
    d.ellipse([cx - hr, py0 + ph - sc(0.12), cx + hr, py0 + ph - sc(0.12) + 2 * hr], fill=BG_DARK)
    # Grüner Status-Punkt oben rechts
    gr = sc(0.032)
    gx, gy = px0 + pw + sc(0.005), py0 + sc(0.02)
    d.ellipse([gx - gr, gy - gr, gx + gr, gy + gr], fill=GREEN)

    if rounded:
        # Abgerundete Ecken (transparent außen) für "any"-Icons
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * 0.22), fill=255)
        out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        out.paste(img, (0, 0), mask)
        return out
    # Für Apple: undurchsichtig, volle Fläche, leicht gerundet
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * 0.005), fill=255)
    out = Image.new("RGBA", (size, size), (11, 42, 111, 255))
    out.paste(img, (0, 0), mask)
    return out


def save(img: Image.Image, name: str, *, opaque: bool = False) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    if opaque:
        bg = Image.new("RGB", img.size, (11, 42, 111))
        bg.paste(img, mask=img.split()[3])
        img = bg.convert("RGB")
    img.save(OUT / name, "PNG", optimize=True)


def main() -> None:
    save(draw_icon(512, rounded=True), "icon-512.png", opaque=True)
    save(draw_icon(192, rounded=True), "icon-192.png", opaque=True)
    # Maskable: Motiv innerhalb der 80%-Safe-Zone (scale 0.78), volle Fläche
    save(draw_icon(512, scale=0.78, rounded=False), "icon-maskable-512.png", opaque=True)
    save(draw_icon(180, rounded=False), "apple-touch-icon-180.png", opaque=True)
    save(draw_icon(32, rounded=True), "favicon-32.png", opaque=True)
    for p in sorted(OUT.glob("*.png")):
        print(p.name, p.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
