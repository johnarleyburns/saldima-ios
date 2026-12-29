#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Draws Saldima's icon and writes it everywhere it is used: "Sm", samarium, element 62.

    pip install shapely cairosvg pillow
    python3 scripts/make-icon.py

It belongs to the Parso element icons (Voxglass V, Platterhead Pt, Cladiron Fe) and keeps their measures: cap height 432, x-height 324,
stem 90.7, superellipse curves, the glyph in a circle of 380, one flat background and one layer of metal. The letters are made of
rectangles and superellipses. No typeface is in them.
"""
import io
import json
import math
import pathlib

import cairosvg
from PIL import Image
from shapely.affinity import translate
from shapely.geometry import Polygon, box
from shapely.ops import unary_union

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOP, BASE, TOP_X = 288.0, 720.0, 396.0
STEM, BAR, POWER = 90.7, 77.8, 3.0

# Display P3, with the place of each in the gradient. Samarium is a silvery metal with a pale yellow in it.
METAL = [(0.0, "sm-pale", (0.9765, 0.9569, 0.8784)), (0.55, "sm-straw", (0.8706, 0.8000, 0.6078)), (1.0, "sm-coin", (0.7216, 0.6157, 0.3725))]
GROUND = {
    "default": [("sm-bg-top", (0.0745, 0.1922, 0.1490)), ("sm-bg-bottom", (0.0235, 0.0627, 0.0471))],
    "dark": [("sm-bg-top-dark", (0.0392, 0.1020, 0.0784)), ("sm-bg-bottom-dark", (0.0118, 0.0235, 0.0196))],
}


def srgb(color):
    """The same colour in sRGB, cut to what it can show."""
    line = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in color]
    turned = [sum(m * c for m, c in zip(row, line)) for row in [
        (1.2249401, -0.2249404, 0.0), (-0.0420569, 1.0420571, 0.0), (-0.0196376, -0.0786361, 1.0982735)]]
    out = [min(1, max(0, c)) for c in turned]
    return tuple(round(255 * (12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055)) for c in out)


def hexed(color):
    return "#%02X%02X%02X" % srgb(color)


def oval(x0, y0, x1, y1, n=POWER):
    """A superellipse in this box."""
    cx, cy, a, b = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    points = []
    for step in range(360):
        t = math.radians(step)
        c, s = math.cos(t), math.sin(t)
        points.append((cx + a * math.copysign(abs(c) ** (2 / n), c), cy + b * math.copysign(abs(s) ** (2 / n), s)))
    return Polygon(points)


def soften(shape):
    """Outer corners of 10, inner ones of 8."""
    return shape.buffer(-10, quad_segs=8).buffer(10, quad_segs=8).buffer(8, quad_segs=8).buffer(-8, quad_segs=8)


def letter_s(width=252.0):
    half, waist = width / 2, (TOP + BASE) / 2
    upper = oval(0, TOP, width, waist + BAR / 2).difference(oval(STEM, TOP + BAR, width - STEM, waist - BAR / 2)).intersection(box(0, TOP, half + 0.5, BASE))
    arm = box(half, TOP, width - 14, TOP + BAR)
    lower = oval(0, waist - BAR / 2, width, BASE).difference(oval(STEM, waist + BAR / 2, width - STEM, BASE - BAR)).intersection(box(half - 0.5, TOP, width, BASE))
    foot = box(10, BASE - BAR, half, BASE)
    return unary_union([upper, arm, lower, foot])


def letter_m(stem=82.0, gap=60.0):
    # One roof over three legs. A notch above the middle one is a smudge at the size of a list.
    bar, step = 67.0, stem + gap
    right = 2 * step + stem
    roof = oval(right - 280, TOP_X, right, TOP_X + 260).union(box(0, TOP_X, right - 140, BASE)).union(box(0, TOP_X + 130, right, BASE))
    for start in (0.0, step):
        hole = oval(start + stem, TOP_X + bar, start + step, TOP_X + bar + 110).union(box(start + stem, TOP_X + bar + 55, start + step, BASE + 20))
        roof = roof.difference(hole)
    return roof


def glyph(gap=33.0):
    s = soften(letter_s())
    both = unary_union([s, translate(soften(letter_m()), s.bounds[2] + gap)])
    x0, _, x1, _ = both.bounds
    return translate(both, 512 - (x0 + x1) / 2)


def path(shape):
    rings = []
    for part in getattr(shape, "geoms", [shape]):
        for ring in [part.exterior, *part.interiors]:
            points = list(ring.simplify(0.05).coords)[:-1]
            rings.append("M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in points) + " Z")
    return " ".join(rings)


def svg(body, defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs>{defs}</defs>{body}</svg>\n'


def gradient(name, y0, y1, stops):
    return (f'<linearGradient id="{name}" gradientUnits="userSpaceOnUse" x1="0" y1="{y0}" x2="0" y2="{y1}">'
            + "".join(f'<stop offset="{place:.3f}" stop-color="{hexed(color)}"/>' for place, color in stops) + "</linearGradient>")


SHAPE = glyph()
D = path(SHAPE)
METAL_FILL = gradient("metal", TOP, BASE, [(place, color) for place, _, color in METAL])
LETTERS = f'<path id="glyph" d="{D}" fill="url(#metal)" fill-rule="evenodd"/>'


def ground(kind):
    return gradient("bg", 0, 1024, [(0, GROUND[kind][0][1]), (1, GROUND[kind][1][1])])


def picture(kind, size=1024):
    whole = svg('<rect id="background" width="1024" height="1024" fill="url(#bg)"/>' + LETTERS, ground(kind) + METAL_FILL)
    data = cairosvg.svg2png(whole.encode(), output_width=size * (1 if size == 1024 else 4), output_height=size * (1 if size == 1024 else 4))
    image = Image.open(io.BytesIO(data)).convert("RGB")
    return image if size == 1024 else image.resize((size, size), Image.LANCZOS)


def light(color):
    line = [c / 255 / 12.92 if c / 255 <= 0.04045 else ((c / 255 + 0.055) / 1.055) ** 2.4 for c in srgb(color)]
    return 0.2126 * line[0] + 0.7152 * line[1] + 0.0722 * line[2]


def write(place, text):
    file = ROOT / place
    file.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(text, str):
        file.write_text(text)
    else:
        text.save(file, optimize=True)


def p3(color):
    return "display-p3:" + ",".join(f"{c:.5f}" for c in color) + ",1.00000"


def main():
    icon = {
        "fill-specializations": [
            {"value": {"linear-gradient": [p3(color) for _, color in GROUND["default"]]}},
            {"appearance": "dark", "value": {"linear-gradient": [p3(color) for _, color in GROUND["dark"]]}}],
        "groups": [{
            "layers": [{
                "fill-specializations": [{"appearance": "tinted", "value": "automatic"}], "glass": True, "image-name": "glyph.svg", "name": "glyph",
                "position": {"scale": 1, "translation-in-points": [0, 0]}}],
            "name": "Glyph", "shadow": {"kind": "layer-color", "opacity": 0.45}, "specular": True, "translucency": {"enabled": False, "value": 0}}],
        "supported-platforms": {"squares": "shared"}}
    write("Saldima/Resources/AppIcon.icon/icon.json", json.dumps(icon, indent=2) + "\n")
    layer = svg(LETTERS, METAL_FILL)
    write("Saldima/Resources/AppIcon.icon/Assets/glyph.svg", layer)
    write("design/icon/layers/glyph.svg", layer)
    write("design/icon/layers/background.svg", svg('<rect id="background" width="1024" height="1024" fill="url(#bg)"/>', ground("default")))
    for name, color in [("black", "#000000"), ("white", "#FFFFFF")]:
        write(f"design/icon/mono/saldima-glyph-{name}.svg", svg(f'<path id="glyph" d="{D}" fill="{color}" fill-rule="evenodd"/>'))
    write("design/icon/png/saldima-1024-appstore.png", picture("default"))
    write("design/icon/png/saldima-1024-dark.png", picture("dark"))
    # Inside the app, at the largest that it is shown.
    mark = "Saldima/Resources/Assets.xcassets/AppMark.imageset/"
    write(mark + "mark.png", picture("default", 512))
    write(mark + "Contents.json", json.dumps({"images": [{"filename": "mark.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for size in (32, 180, 512):
        write(f"site/assets/icon-{size}.png", picture("default", size))
    x0, y0, x1, y1 = SHAPE.bounds
    reach = max(math.dist((512, 512), point) for part in getattr(SHAPE, "geoms", [SHAPE]) for point in part.exterior.coords)
    worst = min((light(color) + 0.05) / (light(GROUND["default"][0][1]) + 0.05) for _, _, color in METAL)
    print(f"box {x0:.0f} {y0:.0f} {x1:.0f} {y1:.0f}, reach {reach:.0f} of 380, contrast {worst:.2f}")
    for _, name, color in METAL:
        print(name, hexed(color))
    for kind in GROUND.values():
        for name, color in kind:
            print(name, hexed(color))


main()
