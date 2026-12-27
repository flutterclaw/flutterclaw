#!/usr/bin/env python3
"""Draws the icons of the app from the mascot in assets/logo.png.

    pip install numpy pillow
    python3 scripts/make-icons.py

iOS gets a light, a dark and a tinted picture; the system adds the background of
the last two. Android gets two layers that it moves against each other, and masks.
The one-colored icon of Android (ic_launcher_monochrome.xml) was drawn by hand.
"""

import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter, ImageOps

ROOT = Path(__file__).resolve().parent.parent
IOS = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
ANDROID = ROOT / "android/app/src/main/res"

NIGHT = (7, 4, 26)
# Lights over the night: center and radius as parts of the side, color, strength.
LIGHTS = [
    ((0.50, 0.52), 0.66, (62, 38, 190), 0.80),
    ((0.27, 0.64), 0.46, (22, 92, 236), 0.55),
    ((0.77, 0.34), 0.44, (150, 44, 226), 0.50),
]


def fall(distance):
    """How much of a light is left at this part of its radius."""
    return np.clip(1 - distance, 0, 1) ** 1.6


def sky(side):
    y, x = np.mgrid[0:side, 0:side] / (side - 1)
    out = np.tile(np.array(NIGHT, float), (side, side, 1))
    for (cx, cy), radius, color, strength in LIGHTS:
        k = fall(np.hypot(x - cx, y - cy) / radius)[..., None] * strength
        out = out * (1 - k) + np.array(color, float) * k
    return Image.fromarray(out.round().astype("uint8"), "RGB").convert("RGBA")


def sky_for_android():
    """The same as a vector picture of 108 dp."""
    stops = [0, 0.15, 0.3, 0.45, 0.6, 0.8, 1]
    whole = 'android:pathData="M0,0h108v108h-108z"'
    out = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Written by scripts/make-icons.py. -->",
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
        '    xmlns:aapt="http://schemas.android.com/aapt"',
        '    android:width="108dp"',
        '    android:height="108dp"',
        '    android:viewportWidth="108"',
        '    android:viewportHeight="108">',
        "    <path",
        '        android:fillColor="#%02X%02X%02X"' % NIGHT,
        f"        {whole} />",
    ]
    for (cx, cy), radius, color, strength in LIGHTS:
        out += [
            f"    <path {whole}>",
            '        <aapt:attr name="android:fillColor">',
            "            <gradient",
            '                android:type="radial"',
            f'                android:centerX="{cx * 108:.2f}"',
            f'                android:centerY="{cy * 108:.2f}"',
            f'                android:gradientRadius="{radius * 108:.2f}">',
        ]
        for stop in stops:
            alpha = round(float(fall(stop)) * strength * 255)
            tone = "#%02X%02X%02X%02X" % (alpha, *color)
            out.append(
                f'                <item android:color="{tone}" android:offset="{stop}" />'
            )
        out += ["            </gradient>", "        </aapt:attr>", "    </path>"]
    return "\n".join([*out, "</vector>", ""])


def cut_out(logo):
    """The mascot without its empty edge, and the circle around it."""
    alpha = np.asarray(logo)[..., 3]
    ys, xs = np.where(alpha > 24)
    mascot = logo.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))
    points = np.argwhere(np.asarray(mascot)[..., 3] > 60)[:, ::-1].astype(float)
    center = points.mean(0)
    for step in range(1, 6000):
        away = points - center
        center += away[np.argmax((away**2).sum(1))] / (step + 1)
    radius = np.sqrt(((points - center) ** 2).sum(1)).max()
    return mascot, center, radius


def put(cut, side, radius):
    """The mascot in the middle of a square, as large as this circle."""
    mascot, center, own = cut
    k = radius / own
    small = mascot.resize(
        (round(mascot.width * k), round(mascot.height * k)), Image.LANCZOS
    )
    out = Image.new("RGBA", (side, side))
    out.alpha_composite(small, tuple(round(side / 2 - c * k) for c in center))
    return out


def shine(layer, blur, strength):
    """Light behind the mascot, azure on the left and violet on the right."""
    x = np.linspace(0, 1, layer.width)[None, :, None]
    color = np.array([70, 150, 255]) * (1 - x) + np.array([206, 110, 255]) * x
    out = Image.fromarray(
        np.tile(color, (layer.height, 1, 1)).round().astype("uint8"), "RGB"
    ).convert("RGBA")
    shape = layer.getchannel("A").filter(ImageFilter.GaussianBlur(blur))
    out.putalpha(shape.point(lambda v: round(v * strength)))
    return out


def shining(layer, scale):
    out = shine(layer, 58 * scale, 0.62)
    out.alpha_composite(shine(layer, 14 * scale, 0.42))
    out.alpha_composite(layer)
    return out


def make_ios(cut):
    side = 1024
    mascot = put(cut, side, 468)
    light = sky(side)
    light.alpha_composite(shining(mascot, 1))
    gray = ImageOps.autocontrast(mascot.convert("RGB").convert("L"), cutoff=1)
    gray = gray.point(lambda v: round(70 + v * 185 / 255))
    tinted = Image.merge("LA", (gray, mascot.getchannel("A")))

    for old in IOS.glob("*.png"):
        old.unlink()
    images = []
    for name, picture, look in (
        ("AppIcon.png", light.convert("RGB"), None),
        ("AppIcon-dark.png", mascot, "dark"),
        ("AppIcon-tinted.png", tinted, "tinted"),
    ):
        picture.save(IOS / name, optimize=True)
        entry = {"filename": name, "idiom": "universal", "platform": "ios"}
        if look:
            entry["appearances"] = [{"appearance": "luminosity", "value": look}]
        images.append(entry | {"size": "1024x1024"})
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    (IOS / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def make_android(cut):
    # A layer has 108 dp, of which a circle of 72 dp is certain to be seen.
    side, dp = 432, 4
    front = shining(put(cut, side, 33.5 * dp), 0.32)
    folder = ANDROID / "drawable-xxxhdpi"
    folder.mkdir(exist_ok=True)
    front.save(folder / "ic_launcher_foreground.webp", quality=92, method=6)
    (ANDROID / "drawable/ic_launcher_background.xml").write_text(sky_for_android())


if __name__ == "__main__":
    cut = cut_out(Image.open(ROOT / "assets/logo.png").convert("RGBA"))
    make_ios(cut)
    make_android(cut)
