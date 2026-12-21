"""Generate tool/icon_1024.png matching lib/openmulty_mark.dart.
Draws a single multicolor ring (cyan->blue gradient) with OPEN stacked
directly above MULTY inside it, no horizontal line, on a transparent
background.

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

U = SIZE / 68
RING_RADIUS = int(U * 29)        # tighter ring so the words carry the mark
RING_WIDTH = int(U * 3)          # thin ring to match #7
OPEN_FONT = int(U * 10.5)        # regular weight
MULTY_FONT = int(U * 17.5)       # bold weight
TARGET_W = int(U * 38)
GAP = int(U * 1.2)


def make_gradient(w: int, h: int, start, end, diagonal: bool) -> Image.Image:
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


def text_bbox(text, font):
    return ImageDraw.Draw(Image.new("RGBA", (1, 1))).textbbox(
        (0, 0), text, font=font)


def draw_scaled_text(canvas, text, font, target_w, center_x, center_y,
                     color):
    b = text_bbox(text, font)
    tw, th = b[2] - b[0], b[3] - b[1]
    if tw <= 0 or th <= 0:
        return
    label = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
    ImageDraw.Draw(label).text((-b[0], -b[1]), text, font=font, fill=color)
    scaled = label.resize((target_w, th), Image.LANCZOS)
    canvas.alpha_composite(scaled, (center_x - target_w // 2,
                                     center_y - th // 2))


def main(out_path: str):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))

    mask = Image.new("L", (SIZE, SIZE), 0)
    md = ImageDraw.Draw(mask)
    md.ellipse(
        (CENTER - RING_RADIUS, CENTER - RING_RADIUS,
         CENTER + RING_RADIUS, CENTER + RING_RADIUS),
        outline=255, width=RING_WIDTH)
    ring_grad = make_gradient(SIZE, SIZE, RING_START, RING_END, True)
    ring_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ring_layer.paste(ring_grad, (0, 0), mask)
    img.alpha_composite(ring_layer)

    open_font = pick_font([
        "segoeui.ttf", "arial.ttf", "DejaVuSans.ttf",
    ], OPEN_FONT)
    multy_font = pick_font([
        "segoeuib.ttf", "arialbd.ttf", "DejaVuSans-Bold.ttf",
    ], MULTY_FONT)

    b_open = text_bbox("OPEN", open_font)
    b_multy = text_bbox("MULTY", multy_font)
    h_open = b_open[3] - b_open[1]
    h_multy = b_multy[3] - b_multy[1]
    span = h_open + GAP + h_multy
    top = CENTER - span // 2
    open_cy = top + h_open // 2
    multy_cy = top + h_open + GAP + h_multy // 2

    draw_scaled_text(img, "OPEN", open_font, TARGET_W, CENTER, open_cy, FG)
    draw_scaled_text(img, "MULTY", multy_font, TARGET_W, CENTER, multy_cy, FG)

    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    img.save(out_path, "PNG")
    print(f"Wrote {out_path} ({os.path.getsize(out_path)} bytes)")


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "icon_1024.png"
    main(out)
