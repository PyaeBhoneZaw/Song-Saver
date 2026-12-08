#!/usr/bin/env python3
"""Generates the SongSaver app logo and every launcher/splash icon from one
drawing definition, so the mark stays crisp and identical across Android and
iOS. Run from the project root:

    python3 tool/generate_icons.py
"""

import math
import os

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

MASTER = 1024
SS = 4  # supersampling factor for anti-aliased edges
S = MASTER * SS

# Brand palette -- keep in sync with lib/theme/app_theme.dart
TOP = (109, 88, 255)      # #6D58FF
MID = (82, 61, 232)       # #523DE8
BOTTOM = (43, 25, 148)    # #2B1994
GLOW = (167, 152, 255)    # #A798FF


# --------------------------------------------------------------------------- #
# background
# --------------------------------------------------------------------------- #
def _gradient(size):
    img = Image.new("RGB", (1, size))
    draw = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        if t < 0.55:
            k = t / 0.55
            color = tuple(round(TOP[i] + (MID[i] - TOP[i]) * k) for i in range(3))
        else:
            k = (t - 0.55) / 0.45
            color = tuple(
                round(MID[i] + (BOTTOM[i] - MID[i]) * k) for i in range(3)
            )
        draw.point((0, y), fill=color)
    return img.resize((size, size), Image.LANCZOS)


def _glow(size, center, radius, color, alpha, steps=220):
    tiny = 320
    layer = Image.new("RGBA", (tiny, tiny), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx, cy = center[0] * tiny, center[1] * tiny
    r_max = radius * tiny
    step_alpha = max(1, int(alpha * 255 / steps))
    for i in range(steps, 0, -1):
        r = r_max * i / steps
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color + (step_alpha,))
    layer = layer.resize((size, size), Image.LANCZOS)
    return layer.filter(ImageFilter.GaussianBlur(size * 0.01))


def background(size):
    img = _gradient(size).convert("RGBA")
    img = Image.alpha_composite(
        img, _glow(size, (0.24, 0.16), 0.85, GLOW, 0.30)
    )
    img = Image.alpha_composite(
        img, _glow(size, (0.92, 0.96), 0.95, (8, 0, 40), 0.22)
    )
    # subtle inner rim light along the top-left edge
    rim = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(rim)
    inset = size * 0.006
    d.rounded_rectangle(
        [inset, inset, size - 1 - inset, size - 1 - inset],
        radius=size * 0.235,
        outline=(255, 255, 255, 46),
        width=max(1, round(size * 0.006)),
    )
    rim = rim.filter(ImageFilter.GaussianBlur(size * 0.004))
    return Image.alpha_composite(img, rim)


# --------------------------------------------------------------------------- #
# the mark: a quaver (music note) drawn from geometry
# --------------------------------------------------------------------------- #
def _cubic(p0, p1, p2, p3, n=60):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        x = u**3 * p0[0] + 3 * u**2 * t * p1[0] + 3 * u * t**2 * p2[0] + t**3 * p3[0]
        y = u**3 * p0[1] + 3 * u**2 * t * p1[1] + 3 * u * t**2 * p2[1] + t**3 * p3[1]
        pts.append((x, y))
    return pts


def note_mask(size, scale=1.0):
    """Returns an L mask of the mark, centred, covering `scale` of the canvas."""
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)

    def p(x, y):
        return ((0.5 + (x - 0.5) * scale) * size, (0.5 + (y - 0.5) * scale) * size)

    # note head -- a rotated ellipse
    cx, cy = 0.445, 0.685
    rx, ry = 0.118, 0.088
    angle = math.radians(-24)
    head = []
    for i in range(240):
        t = 2 * math.pi * i / 240
        x = rx * math.cos(t)
        y = ry * math.sin(t)
        head.append(
            p(
                cx + x * math.cos(angle) - y * math.sin(angle),
                cy + x * math.sin(angle) + y * math.cos(angle),
            )
        )
    d.polygon(head, fill=255)

    # stem
    stem_l, stem_r = 0.531, 0.600
    stem_top = 0.300
    stem_bottom = 0.690
    d.rounded_rectangle(
        [p(stem_l, stem_top)[0], p(stem_l, stem_top)[1],
         p(stem_r, stem_bottom)[0], p(stem_r, stem_bottom)[1]],
        radius=(p(stem_r, 0)[0] - p(stem_l, 0)[0]) / 2,
        fill=255,
    )

    # flag
    outer = _cubic((0.595, 0.295), (0.760, 0.325), (0.815, 0.435), (0.720, 0.610))
    inner = _cubic((0.720, 0.610), (0.748, 0.470), (0.700, 0.408), (0.606, 0.440))
    d.polygon([p(*pt) for pt in outer + inner], fill=255)

    return mask


def mark_layer(size, scale=1.0, shadow=True):
    mask = note_mask(size, scale)

    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    if shadow:
        shadow_mask = mask.filter(ImageFilter.GaussianBlur(size * 0.018))
        shadow_img = Image.new("RGBA", (size, size), (16, 4, 52, 0))
        shadow_img.putalpha(shadow_mask.point(lambda a: int(a * 0.48)))
        offset = round(size * 0.012)
        layer.alpha_composite(shadow_img, dest=(offset, offset))

    white = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    white.putalpha(mask)
    layer.alpha_composite(white)
    return layer


def rounded_icon(master, radius_ratio=0.225):
    size = master.size[0]
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, size - 1, size - 1], radius=size * radius_ratio, fill=255
    )
    out = master.copy()
    out.putalpha(mask)
    return out


# --------------------------------------------------------------------------- #
# icon variants
# --------------------------------------------------------------------------- #
def build_square_master():
    """Full-bleed square icon (iOS marketing, splash) -- opaque."""
    bg = background(S)
    bg.alpha_composite(mark_layer(S, 0.56))
    return bg.convert("RGB")


def build_legacy_master():
    """Pre-adaptive Android icon: rounded square on transparent corners."""
    bg = background(S)
    bg.alpha_composite(mark_layer(S, 0.56))
    return rounded_icon(bg)


def build_adaptive_master(monochrome=False):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    if monochrome:
        mask = note_mask(S, 0.52)
        white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
        white.putalpha(mask)
        layer.alpha_composite(white)
    else:
        layer.alpha_composite(mark_layer(S, 0.52))
    return layer


def build_logo_master():
    """In-app logo used on the home hero."""
    bg = background(S)
    bg.alpha_composite(mark_layer(S, 0.58))
    return rounded_icon(bg, 0.235)


def build_note_master():
    mask = note_mask(S, 0.92)
    white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
    white.putalpha(mask)
    return white


def save(img, *parts):
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, "PNG", optimize=True)
    print("wrote", os.path.relpath(path, ROOT), img.size)


# --------------------------------------------------------------------------- #
# main
# --------------------------------------------------------------------------- #
def main():
    res = os.path.join(ROOT, "android", "app", "src", "main", "res")

    # Draw the master art once, then only resample for each output size.
    print("drawing masters…")
    square_master = build_square_master()
    legacy_master = build_legacy_master()
    logo_master = build_logo_master()
    foreground_master = build_adaptive_master()
    mono_master = build_adaptive_master(monochrome=True)
    note_master = build_note_master()

    def resize(img, size):
        return img.resize((size, size), Image.LANCZOS)

    densities = {
        "mdpi": 1,
        "hdpi": 1.5,
        "xhdpi": 2,
        "xxhdpi": 3,
        "xxxhdpi": 4,
    }

    for name, factor in densities.items():
        save(resize(legacy_master, round(48 * factor)), res, f"mipmap-{name}", "ic_launcher.png")
        save(
            resize(foreground_master, round(108 * factor)),
            res, f"mipmap-{name}", "ic_launcher_foreground.png",
        )
        save(
            resize(mono_master, round(108 * factor)),
            res, f"mipmap-{name}", "ic_launcher_monochrome.png",
        )

    adaptive = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />
</adaptive-icon>
"""
    for filename in ("ic_launcher.xml", "ic_launcher_round.xml"):
        path = os.path.join(res, "mipmap-anydpi-v26", filename)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as handle:
            handle.write(adaptive)
        print("wrote", os.path.relpath(path, ROOT))

    # Adaptive background as a drawable gradient that mirrors the icon.
    gradient_xml = """<?xml version=\"1.0\" encoding=\"utf-8\"?>
<shape xmlns:android=\"http://schemas.android.com/apk/res/android\"
    android:shape=\"rectangle\">
    <gradient
        android:angle=\"270\"
        android:startColor=\"#6D58FF\"
        android:centerColor=\"#523DE8\"
        android:endColor=\"#2B1994\"
        android:type=\"linear\" />
</shape>
"""
    path = os.path.join(res, "drawable", "ic_launcher_background.xml")
    with open(path, "w") as handle:
        handle.write(gradient_xml)
    print("wrote", os.path.relpath(path, ROOT))

    # iOS icons
    ios = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    ios_sizes = {
        "Icon-App-20x20@1x.png": 20,
        "Icon-App-20x20@2x.png": 40,
        "Icon-App-20x20@3x.png": 60,
        "Icon-App-29x29@1x.png": 29,
        "Icon-App-29x29@2x.png": 58,
        "Icon-App-29x29@3x.png": 87,
        "Icon-App-40x40@1x.png": 40,
        "Icon-App-40x40@2x.png": 80,
        "Icon-App-40x40@3x.png": 120,
        "Icon-App-60x60@2x.png": 120,
        "Icon-App-60x60@3x.png": 180,
        "Icon-App-76x76@1x.png": 76,
        "Icon-App-76x76@2x.png": 152,
        "Icon-App-83.5x83.5@2x.png": 167,
        "Icon-App-1024x1024@1x.png": 1024,
    }
    for filename, size in ios_sizes.items():
        save(resize(square_master, size), ios, filename)

    # In-app brand assets
    save(resize(logo_master, 512), "assets", "branding", "app_logo.png")
    save(resize(square_master, 1024), "assets", "branding", "app_icon.png")
    save(resize(note_master, 256), "assets", "branding", "note_white.png")

    # Splash logo (drawable-nodpi so it is not scaled by density buckets)
    save(resize(logo_master, 288), res, "drawable-nodpi", "splash_logo.png")


if __name__ == "__main__":
    main()
