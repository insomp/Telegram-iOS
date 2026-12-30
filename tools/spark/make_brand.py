#!/usr/bin/env python3
"""Draws the app's icon and marks, which replace Telegram's.

    tools/spark/make_brand.py

Needs rsvg-convert (brew install librsvg). Telegram's terms do not let other apps use its name or its paper plane.
"""
import gzip
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
APP = ROOT / "Telegram/Telegram-iOS"
IMAGES = ROOT / "submodules/TelegramUI/Images.xcassets"
COLOR = "#9B1C2E"  # Firo's burgundy
# The logo: white shapes on a burgundy square of 100 by 100, drawn with straight lines (L) and curves (Q).
LOGO = ("M 19 55 L 36 24 Q 38 20 44 20 L 83 20 L 74 36 L 48 36 Q 46 36 45 38 L 35 55 Z "
        "M 17 80 L 26 64 L 52 64 Q 54 64 55 62 L 65 45 L 81 45 L 64 76 Q 62 80 56 80 Z "
        "M 49 43 L 59 43 L 51 57 L 41 57 Z")
LOGO_WIDTH = 66  # of the white shapes


def outlines(width, height, w):
    """The white shapes, w wide together, in the middle of a picture. Each is a list of (point, control before it,
    control after it)."""
    k = w / LOGO_WIDTH
    shapes, tokens = [], LOGO.split()
    while tokens:
        c = tokens.pop(0)
        if c == "Z":
            # The last line leads back to the start by itself.
            continue
        points = []
        for _ in range(2 if c == "Q" else 1):
            x, y = float(tokens.pop(0)), float(tokens.pop(0))
            points.append((width / 2 + (x - 50) * k, height / 2 + (y - 50) * k))
        if c == "M":
            shapes.append([])
        if c == "Q":
            start, (control, end) = shapes[-1][-1], points
            # A curve with one control point as one with two.
            near = lambda p: tuple(u + (v - u) * 2 / 3 for u, v in zip(p, control))
            shapes[-1][-1] = (start[0], start[1], near(start[0]))
            shapes[-1].append((end, near(end), None))
        else:
            shapes[-1].append((points[0], None, None))
    return shapes


def path(shapes):
    f = lambda p: "%.3f %.3f" % p
    d = []
    for shape in shapes:
        d.append("M" + f(shape[0][0]))
        for i, (start, _, after) in enumerate(shape):
            p, before, _ = shape[(i + 1) % len(shape)]
            d.append(f"C{f(after or start)} {f(before or p)} {f(p)}" if after or before else "L" + f(p))
        d.append("Z")
    return "".join(d)


def svg(width, height, w, color, back=None, corner=0):
    rect = f'<rect width="{width}" height="{height}" rx="{corner}" fill="{back}"/>' if back else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">{rect}'
            f'<path fill="{color}" d="{path(outlines(width, height, w))}"/></svg>\n')


def write(file, data):
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes(data.encode() if isinstance(data, str) else data)


def convert(text, kind, scale=1):
    if kind.startswith("pdf"):
        text = re.sub(r'(width|height)="(\d+)"', r'\1="\2pt"', text, count=2)
    return subprocess.run(["rsvg-convert", "-f", kind, "-z", str(scale)], input=text.encode(), stdout=subprocess.PIPE, check=True).stdout


def image_set(name, text, template=False):
    folder = IMAGES / f"{name}.imageset"
    file = name.split("/")[-1].lower() + ".svg"
    write(folder / file, text)
    contents = {"images": [{"filename": file, "idiom": "universal"}], "info": {"author": "xcode", "version": 1},
                "properties": {"preserves-vector-representation": True}}
    if template:
        contents["properties"]["template-rendering-intent"] = "template"
    write(folder / "Contents.json", json.dumps(contents, indent=2) + "\n")


def still_animation(like):
    """An animation in which the mark stands still, as long and as large as the one it replaces."""
    old = json.loads(gzip.decompress(like.read_bytes()))
    items = []
    for n, shape in enumerate(outlines(old["w"], old["h"], old["w"] * 0.5)):
        rel = lambda p, q: [round(q[0] - p[0], 3), round(q[1] - p[1], 3)] if q else [0, 0]
        items.append({"ty": "sh", "ind": n, "nm": f"Path {n + 1}", "ks": {"a": 0, "k": {
            "c": True, "v": [[round(c, 3) for c in p] for p, _, _ in shape],
            "i": [rel(p, b) for p, b, _ in shape], "o": [rel(p, a) for p, _, a in shape]}}})
    still = lambda v: {"a": 0, "k": v}
    items.append({"ty": "fl", "nm": "Fill", "c": still([1, 1, 1, 1]), "o": still(100), "r": 2})
    items.append({"ty": "tr", "p": still([0, 0]), "a": still([0, 0]), "s": still([100, 100]), "r": still(0), "o": still(100)})
    layer = {"ddd": 0, "ind": 1, "ty": 4, "nm": "Mark", "sr": 1, "ao": 0, "ip": old["ip"], "op": old["op"], "st": 0, "bm": 0,
             "ks": {"o": still(100), "r": still(0), "p": still([0, 0, 0]), "a": still([0, 0, 0]), "s": still([100, 100, 100])},
             "shapes": [{"ty": "gr", "nm": "Mark", "it": items}]}
    new = {"tgs": 1, "v": "5.5.2", "fr": old["fr"], "ip": old["ip"], "op": old["op"], "w": old["w"], "h": old["h"], "nm": "Mark",
           "ddd": 0, "assets": [], "layers": [layer]}
    write(like, gzip.compress(json.dumps(new, separators=(",", ":")).encode(), mtime=0))


def main():
    write(APP / "Telegram.icon/Assets/Mark.svg", svg(1024, 1024, 676, "#FFFFFF"))
    write(APP / "Telegram.icon/icon.json", json.dumps({
        "fill": {"solid": "srgb:%.5f,%.5f,%.5f,1.00000" % tuple(int(COLOR[i:i + 2], 16) / 255 for i in (1, 3, 5))},
        "groups": [{
            "layers": [{"glass": True, "image-name": "Mark.svg", "name": "Mark"}],
            "shadow": {"kind": "neutral", "opacity": 0.5},
            "translucency": {"enabled": False, "value": 0.5},
        }],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }, indent=2) + "\n")

    image_set("Spark/AppIcon", svg(60, 60, 39.6, "#FFFFFF", COLOR))
    # With its own background, so that it suits light and dark.
    image_set("Spark/Logo", svg(88, 88, 58, "#FFFFFF", COLOR, 17.6))
    for name, w, h, mark in (("Share/QrPlaneIcon", 72, 72, 38), ("Chat/Links/QrLogo", 72, 72, 38)):
        folder = IMAGES / f"{name}.imageset"
        write(folder / "ic_qrlogo.pdf", convert(svg(w, h, mark, "#FFFFFF"), "pdf1.5"))
    write(IMAGES / "Call/CallTitleLogo.imageset/ic_calls_tlogo.pdf", convert(svg(20, 15, 14, "#FFFFFF"), "pdf1.5"))
    write(IMAGES / "Chat/Context Menu/Telegram.imageset/tlogo_24.pdf", convert(svg(24, 24, 18, "#FFFFFF"), "pdf1.5"))
    write(APP / "Icons.xcassets/Shortcuts/AppIcon.imageset/tlogo_24.pdf", convert(svg(24, 24, 18, "#000000"), "pdf1.5"))
    for scale in (2, 3):
        write(IMAGES / f"Call/CallKitLogo.imageset/CallKitLogo@{scale}x.png", convert(svg(40, 40, 30, "#FFFFFF"), "png", scale))
    for name in ("PlaneLogo", "PlaneLogoPlain"):
        still_animation(APP / f"Resources/{name}.tgs")


if __name__ == "__main__":
    main()
