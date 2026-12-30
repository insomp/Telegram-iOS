#!/usr/bin/env python3
"""Draws the app's icon and marks, which replace Telegram's.

    tools/spark/make_brand.py

Needs rsvg-convert (brew install librsvg). Telegram's terms do not let other apps use its name or its paper plane.
"""
import gzip
import json
import math
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
APP = ROOT / "Telegram/Telegram-iOS"
IMAGES = ROOT / "submodules/TelegramUI/Images.xcassets"
COLOR = "#8F2647"
K = 0.5523  # a quarter circle as a cubic curve


def outlines(width, height, w):
    """The mark, a speech bubble w wide with a spark cut out of it, in the middle of a picture. Each outline is a list
    of (point, control before it, control after it)."""
    h = w * 0.84
    x, y, r = (width - w) / 2, (height - h) / 2 - w * 0.04, w * 0.30
    c = r * K
    bubble = [
        ((x + r, y), (x + r - c, y), None),
        ((x + w - r, y), None, (x + w - r + c, y)),
        ((x + w, y + r), (x + w, y + r - c), None),
        ((x + w, y + h - r), None, (x + w, y + h - r + c)),
        ((x + w - r, y + h), (x + w - r + c, y + h), None),
        ((x + w * 0.42, y + h), None, None),
        ((x + w * 0.13, y + h * 1.17), None, None),
        ((x + w * 0.16, y + h * 0.965), None, (x + w * 0.06, y + h * 0.91)),
        ((x, y + h - r), (x, y + h - r + c * 0.6), None),
        ((x, y + r), None, (x, y + r - c)),
    ]
    cx, cy, s, waist = width / 2, y + h / 2, w * 0.32, 0.2
    spark = []
    for k in range(4):
        a = math.pi / 2 * k - math.pi / 2
        p = (cx + s * math.cos(a), cy + s * math.sin(a))
        around = []
        for m in (a - math.pi / 4, a + math.pi / 4):
            q = (cx + s * waist * math.cos(m), cy + s * waist * math.sin(m))
            around.append(tuple(u + (v - u) * 2 / 3 for u, v in zip(p, q)))
        spark.append((p, around[0], around[1]))
    return [bubble, spark]


def path(shapes):
    f = lambda p: "%.3f %.3f" % p
    d = []
    for shape in shapes:
        d.append("M" + f(shape[0][0]))
        for i, (_, _, after) in enumerate(shape):
            p, before, _ = shape[(i + 1) % len(shape)]
            start = shape[i][0]
            d.append(f"C{f(after or start)} {f(before or p)} {f(p)}" if after or before else "L" + f(p))
        d.append("Z")
    return "".join(d)


def svg(width, height, w, color, back=None):
    rect = f'<rect width="{width}" height="{height}" fill="{back}"/>' if back else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">{rect}'
            f'<path fill="{color}" fill-rule="evenodd" d="{path(outlines(width, height, w))}"/></svg>\n')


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
    write(APP / "Telegram.icon/Assets/Mark.svg", svg(1024, 1024, 540, "#FFFFFF"))
    write(APP / "Telegram.icon/icon.json", json.dumps({
        "fill": {"automatic-gradient": "srgb:%.5f,%.5f,%.5f,1.00000" % tuple(int(COLOR[i:i + 2], 16) / 255 for i in (1, 3, 5))},
        "groups": [{
            "layers": [{"glass": True, "image-name": "Mark.svg", "name": "Mark"}],
            "shadow": {"kind": "neutral", "opacity": 0.5},
            "translucency": {"enabled": False, "value": 0.5},
        }],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }, indent=2) + "\n")

    image_set("Spark/AppIcon", svg(60, 60, 31, "#FFFFFF", COLOR))
    image_set("Spark/Logo", svg(88, 88, 76, COLOR))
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
