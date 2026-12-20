"""Generate tool/icon_1024.png matching lib/openmulty_mark.dart.
Draws a single multicolor ring (cyan->blue gradient) with OPEN/line/MULTY
inside it on a transparent background.

Pillow-based fallback for test/export_icon_test.dart, which hangs
inside boundary.toImage() on this Windows/Flutter combination. Run:

    cd apps/multy_mobile
    python tool/gen_icon.py tool/icon_1024.png
    dart run flutter_launcher_icons

Keep the ring/font ratios in sync with lib/openmulty_mark.dart; the
exported PNG is the only thing flutter_launcher_icons sees for every
mipmap density and the iOS AppIcon set."""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

SIZE = 1024
CENTER = SIZE // 2

RING_START = (0x67, 0xE8, 0xF9, 255)
RING_END = (0x3B, 0x82, 0xF6, 255)
FG = (0x1A, 0x1F, 0x2E, 255)

RING_RADIUS = int(SIZE * 33 / 68)      # 496
RING_WIDTH = int(SIZE * 4 / 68)        # 60
LINE_HALF_W = int(SIZE * 19 / 68)      # 286
LINE_THICK = max(2, int(SIZE * 1.1 / 68))  # 16
OPEN_FONT = int(SIZE * 10 / 68)        # 150
MULTY_FONT = int(SIZE * 18 / 68)       # 271
TARGET_W = int(SIZE * 44 / 68)         # 662
OPEN_Y = CENTER - int(SIZE * 7 / 68)   # offset up from center
MULTY_Y = CENTER + int(SIZE * 10 / 68) # offset down from center


def make_gradient(w: int, h: int, start, end, diagonal: bool) -> Image.Image:
    """topLeft -> bottomRight (diagonal) or left -> right (horizontal)."""
    grad = Image.new("RGBA", (w, h))
    px = grad.load()
    for y in range(h):
        for x in range(w):
            if diagonal:
                t = (x + y) / (w + h - 2) if (w + h) > 2 else 0
            else:
                t = x / (w - 1) if w > 1 else 0
            r = int(start[0] + (end[0] - start[0]) * t)
            g = int(start[1] + (end[1] - start[1]) * t)
            b = int(start[2] + (end[2] - start[2]) * t)
            a = int(start[3] + (end[3] - start[3]) * t)
            px[x, y] = (r, g, b, a)
    return grad


def pick_font(candidates, size):
    for name in candidates:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def draw_scaled_text(canvas: Image.Image, text: str, font, target_w: int,
                     center_x: int, center_y: int, color):
    """Render text at its natural width, then x-scale it to target_w,
    centered at (center_x, center_y). Matches Flutter painter:
    canvas.scale(scale, 1.0) around the center."""
    # Measure natural
    tmp = Image.new("RGBA", (1, 1))
    d = ImageDraw.Draw(tmp)
    bbox = d.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    if tw <= 0 or th <= 0:
        return
    # Render into a tight image
    label = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
    ld = ImageDraw.Draw(label)
    ld.text((-bbox[0], -bbox[1]), text, font=font, fill=color)
    # Horizontal scale to target_w, keep height
    scaled = label.resize((target_w, th), Image.LANCZOS)
    # Paste centered
    canvas.alpha_composite(scaled, (center_x - target_w // 2,
                                     center_y - th // 2))


def main(out_path: str):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))

    # Ring: draw a mask (alpha only), then colourize with a diagonal
    # gradient, then composite.
    mask = Image.new("L", (SIZE, SIZE), 0)
    md = ImageDraw.Draw(mask)
    left = CENTER - RING_RADIUS
    top = CENTER - RING_RADIUS
    right = CENTER + RING_RADIUS
    bottom = CENTER + RING_RADIUS
    md.ellipse((left, top, right, bottom), outline=255, width=RING_WIDTH)
    ring_grad = make_gradient(SIZE, SIZE, RING_START, RING_END,
                              diagonal=True)
    ring_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ring_layer.paste(ring_grad, (0, 0), mask)
    img.alpha_composite(ring_layer)

    # Horizontal line: left-to-right gradient, thickness LINE_THICK
    line_w = LINE_HALF_W * 2
    line_grad = make_gradient(line_w, LINE_THICK, RING_START, RING_END,
                              diagonal=False)
    img.alpha_composite(line_grad,
                        (CENTER - LINE_HALF_W, CENTER - LINE_THICK // 2))

    # Fonts: prefer DejaVu Sans Bold / Black if present (shipped with
    # Pillow); otherwise fall back to Windows Arial.
    open_font = pick_font([
        "arialbd.ttf", "DejaVuSans-Bold.ttf", "arial.ttf",
    ], OPEN_FONT)
    multy_font = pick_font([
        "ariblk.ttf", "arialbd.ttf", "DejaVuSans-Bold.ttf", "arial.ttf",
    ], MULTY_FONT)

    draw_scaled_text(img, "OPEN", open_font, TARGET_W, CENTER, OPEN_Y, FG)
    draw_scaled_text(img, "MULTY", multy_font, TARGET_W, CENTER, MULTY_Y, FG)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    img.save(out_path, "PNG")
    print(f"Wrote {out_path} ({os.path.getsize(out_path)} bytes)")


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "icon_1024.png"
    main(out)
