#!/usr/bin/env python3
"""
Builds logo_debian.bin for Xiaomi Blossom (720x1600 BGRA, MediaTek LOGO partition)
by replacing boot splash slots [0] and [38] in Alpican's logo_redmi_alpine.bin
with a Debian boot splash image.
"""
import argparse
import os
import struct
import zlib
from PIL import Image, ImageDraw, ImageFont


def render_debian_splash(logo_png: str | None, width: int = 720, height: int = 1600) -> bytes:
    canvas = Image.new("RGBA", (width, height), (0, 0, 0, 255))
    draw = ImageDraw.Draw(canvas)

    if logo_png and os.path.exists(logo_png):
        swirl = Image.open(logo_png).convert("RGBA")
        target_w = 240
        target_h = int(swirl.height * (target_w / swirl.width))
        swirl = swirl.resize((target_w, target_h), Image.Resampling.LANCZOS)
        x = (width - target_w) // 2
        y = (height - target_h) // 2 - 80
        canvas.alpha_composite(swirl, (x, y))
        text_y = y + target_h + 36
    else:
        # Fallback geometric Debian-red emblem if PNG not provided
        cx, cy, r = width // 2, height // 2 - 80, 95
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(215, 10, 83, 255), width=16)
        draw.ellipse((cx - r // 2, cy - r // 2, cx + r // 2, cy + r // 2), outline=(215, 10, 83, 255), width=12)
        text_y = cy + r + 40

    font_big = None
    font_small = None
    for fp in (
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    ):
        if os.path.exists(fp):
            font_big = ImageFont.truetype(fp, 52)
            font_small = ImageFont.truetype(fp, 24)
            break
    if font_big is None:
        font_big = ImageFont.load_default()
        font_small = ImageFont.load_default()

    title = "debian"
    bbox = draw.textbbox((0, 0), title, font=font_big)
    tw = bbox[2] - bbox[0]
    draw.text(((width - tw) // 2, text_y), title, fill=(255, 255, 255, 255), font=font_big)

    sub = "Redmi 9C NFC"
    sbbox = draw.textbbox((0, 0), sub, font=font_small)
    sw = sbbox[2] - sbbox[0]
    draw.text(((width - sw) // 2, height - 120), sub, fill=(160, 160, 160, 255), font=font_small)

    # Convert RGBA -> BGRA bytes for MediaTek LK
    r, g, b, a = canvas.split()
    bgra = Image.merge("RGBA", (b, g, r, a))
    return bgra.tobytes()


def main() -> int:
    parser = argparse.ArgumentParser(description="Build logo_debian.bin from base MTK logo.bin")
    parser.add_argument("--base-logo", required=True, help="Path to Alpican logo_redmi_alpine.bin")
    parser.add_argument("--png", default=None, help="Optional Debian logo PNG path")
    parser.add_argument("--output", required=True, help="Output logo_debian.bin")
    args = parser.parse_args()

    with open(args.base_logo, "rb") as f:
        data = f.read()

    mtk_hdr = bytearray(data[:512])
    count, block_size = struct.unpack("<II", data[512:520])
    offsets = list(struct.unpack(f"<{count}I", data[520 : 520 + 4 * count]))

    chunks = []
    for i in range(count):
        start = 512 + offsets[i]
        end = 512 + (offsets[i + 1] if i + 1 < count else block_size)
        chunks.append(data[start:end])

    splash_bgra = render_debian_splash(args.png)
    splash_z = zlib.compress(splash_bgra, level=9)

    for idx in (0, 38, 61, 62):
        if idx < count:
            chunks[idx] = splash_z

    new_offsets = []
    cur = 8 + 4 * count
    for c in chunks:
        new_offsets.append(cur)
        cur += len(c)

    new_block_size = cur
    # Update dsize in MTK 512-byte partition header (offset 4..8)
    struct.pack_into("<I", mtk_hdr, 4, new_block_size)

    out_dir = os.path.dirname(os.path.abspath(args.output))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    with open(args.output, "wb") as f:
        f.write(mtk_hdr)
        f.write(struct.pack("<II", count, new_block_size))
        f.write(struct.pack(f"<{count}I", *new_offsets))
        for c in chunks:
            f.write(c)

    print(f"Wrote {args.output}: {count} logos, total={512 + new_block_size} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
