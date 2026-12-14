#!/usr/bin/env python3
"""A stand-in for FBInk that draws into a PNG instead of the Kindle's screen.

Only the options dashboard.sh uses are understood: -e -k -B -C -g -t -m -o -s -f -c (others are
ignored). The canvas is the file in $FAKE_FBINK_CANVAS (758x1024, 8-bit grayscale).
Used by tools/preview.sh to preview the dashboard on a computer.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

W, H = 758, 1024
CANVAS = os.environ.get("FAKE_FBINK_CANVAS", "canvas.png")


def color(name, default):
    if not name:
        return default
    name = name.upper()
    if name == "BLACK":
        return 0
    if name == "WHITE":
        return 255
    if name.startswith("GRAY") and len(name) == 5:
        return int(name[4], 16) * 17
    return default


def kv(spec):
    out = {}
    for part in spec.split(","):
        if "=" in part:
            k, v = part.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def main(argv):
    if "-e" in argv:
        print(f"viewWidth={W};viewHeight={H};")
        return
    img = Image.open(CANVAS) if os.path.exists(CANVAS) else Image.new("L", (W, H), 255)
    d = ImageDraw.Draw(img)
    fg, bg, center, overlay = None, None, False, False
    clear_rect, image, text_spec, text = None, None, None, None
    i = 0
    while i < len(argv):
        a = argv[i]
        nxt = argv[i + 1] if i + 1 < len(argv) else None
        if a == "--":
            text = " ".join(argv[i + 1:])
            break
        if a == "-B":
            bg = nxt; i += 2; continue
        if a == "-C":
            fg = nxt; i += 2; continue
        if a == "-m":
            center = True
        elif a == "-o":
            overlay = True
        elif a == "-c":
            d.rectangle([0, 0, W, H], fill=255)
        elif a == "-k":
            if nxt and "=" in nxt and not nxt.startswith("-"):
                clear_rect = kv(nxt); i += 2; continue
            clear_rect = {}
        elif a == "-g":
            image = kv(nxt); i += 2; continue
        elif a == "-t":
            text_spec = kv(nxt); i += 2; continue
        elif a == "-s":
            if nxt and "=" in nxt and not nxt.startswith("-"):
                i += 2; continue
        i += 1

    if clear_rect is not None:
        c = color(bg, 255)
        if clear_rect:
            x, y = int(clear_rect["left"]), int(clear_rect["top"])
            w, h = int(clear_rect["width"]), int(clear_rect["height"])
            d.rectangle([x, y, x + w - 1, y + h - 1], fill=c)
        else:
            d.rectangle([0, 0, W, H], fill=c)
    if image:
        im = Image.open(image["file"]).convert("L")
        w, h = int(image.get("w", im.width)), int(image.get("h", im.height))
        if (w, h) != im.size:
            im = im.resize((w, h), Image.LANCZOS)
        img.paste(im, (int(image["x"]), int(image["y"])))
    if text_spec and text is not None:
        px = int(text_spec.get("px", 24))
        font = ImageFont.truetype(text_spec["regular"], max(1, round(px * 2048 / 2288)))
        top = int(text_spec.get("top", 0))
        left = int(text_spec.get("left", 0))
        right = int(text_spec.get("right", 0))
        tw = d.textlength(text, font=font)
        x = left + ((W - right - left) - tw) / 2 if center else left
        pos = (x, top + px * 1854 / 2288)
        if overlay:
            # -o: glyph pixels take the inverse of what is underneath
            mask = Image.new("L", img.size, 0)
            ImageDraw.Draw(mask).text(pos, text, font=font, fill=255, anchor="ls")
            img.paste(Image.eval(img, lambda v: 255 - v), (0, 0), mask)
        else:
            d.text(pos, text, font=font, fill=color(fg, 0), anchor="ls")
    img.save(CANVAS)


if __name__ == "__main__":
    main(sys.argv[1:])
