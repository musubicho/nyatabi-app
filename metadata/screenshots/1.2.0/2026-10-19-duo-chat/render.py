#!/usr/bin/env python3
# /// script
# dependencies = ["Pillow", "numpy"]
# ///
"""Compose the Duo edition of the current rounded Nyatabi screenshot design."""
import hashlib
import importlib.util
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent
VISUALS = Path.home() / "git/innei-repo/SKILL/skills/content/product-visuals/scripts/compose.py"
BEZEL = Path.home() / ".cache/product-visuals/duo/inner-star-white-landscape.png"
FONTS = Path.home() / "git/innei-repo/nyatabi-promo/public/fonts"
SIZE = (2853, 2007)
SOURCE = "bdf3ed8508ad459010a2b17a6224479cd47f670f"


def render():
    output = ROOT / "out"
    if output.exists():
        raise ValueError("Choose a new run folder instead of overwriting a reviewed deck")
    deck = json.loads((ROOT / "deck.json").read_text())
    spec = importlib.util.spec_from_file_location("visuals", VISUALS)
    visuals = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(visuals)
    y, x = np.mgrid[:SIZE[1], :SIZE[0]]
    radius = np.clip(np.sqrt(((x / SIZE[0] - 0.5) / 0.8) ** 2 + ((y / SIZE[1] - 0.12) / 1.1) ** 2), 0, 1)
    colors = np.array([[255, 250, 242], [245, 238, 228], [236, 227, 214]])
    background = Image.fromarray(np.stack([np.interp(radius, [0, 0.68, 1], colors[:, c]) for c in range(3)], axis=-1).astype("uint8"))
    records = []
    for locale, content in deck.items():
        font_path = FONTS / ("ResourceHanRoundedCN-Bold.ttf" if locale == "zh-Hans" else "ZenMaruGothic-Bold.ttf")
        brand_font = ImageFont.truetype(str(font_path), 48)
        for slide in content["slides"]:
            capture = ROOT / "captures" / locale / f"{slide['id']}.png"
            with Image.open(capture) as screenshot:
                if screenshot.size != SIZE:
                    raise ValueError(f"{capture}: expected native landscape Duo framebuffer, got {screenshot.size}")
                device = visuals.scale_to_height(visuals.frame_device_image(Image.open(BEZEL), screenshot), 1350)
            shadow, offset = visuals.contact_shadow(device, blur=38, opacity=0.20, spread=0.86)
            canvas = background.convert("RGBA")
            left, top = (SIZE[0] - device.width) // 2, 580
            canvas.alpha_composite(shadow, (left + offset[0], top + offset[1]))
            canvas.alpha_composite(device, (left, top))
            draw = ImageDraw.Draw(canvas)
            draw.text((SIZE[0] / 2, 105), content["name"], font=brand_font, fill="#bf381d", anchor="mt")
            title_font = ImageFont.truetype(str(font_path), 128)
            while draw.multiline_textbbox((0, 0), slide["title"], font=title_font, spacing=16)[2] > SIZE[0] - 300:
                title_font = ImageFont.truetype(str(font_path), title_font.size - 2)
            title_bounds = draw.multiline_textbbox((SIZE[0] / 2, 170), slide["title"], font=title_font, spacing=16, align="center", anchor="ma")
            assert title_bounds[3] < top - 50, title_bounds
            draw.multiline_text((SIZE[0] / 2, 170), slide["title"], font=title_font, spacing=16, fill="#29251f", align="center", anchor="ma")
            target = output / locale / f"{slide['id']}.jpg"
            target.parent.mkdir(parents=True, exist_ok=True)
            canvas.convert("RGB").save(target, quality=95, subsampling=0)
            with Image.open(target) as check:
                assert check.size == SIZE and check.mode == "RGB"
            records.append({"locale": locale, "id": slide["id"], "captureSha256": hashlib.sha256(capture.read_bytes()).hexdigest(),
                            "outputSha256": hashlib.sha256(target.read_bytes()).hexdigest(), "titleBounds": title_bounds})
            print(f"Rendered {locale}/{slide['id']}", flush=True)
    (ROOT / "render-provenance.json").write_text(json.dumps({"sourceCommit": SOURCE, "displayType": "APP_IPHONE_DUO", "size": SIZE,
        "designSource": "metadata/screenshots/1.1.0/2026-10-18-rounded", "bezelSource": "https://devimages-cdn.apple.com/design/resources/download/Bezel-iPhone-Duo.dmg",
        "bezelSha256": hashlib.sha256(BEZEL.read_bytes()).hexdigest(), "slides": records}, ensure_ascii=False, indent=2) + "\n")
    for locale in deck:
        files = sorted((output / locale).glob("*.jpg"))
        sheet = Image.new("RGB", (1280, ((len(files) + 1) // 2) * 480), "#f5eee4")
        for index, path in enumerate(files):
            with Image.open(path) as image:
                image.thumbnail((620, 437))
                sheet.paste(image, ((index % 2) * 640 + 10, (index // 2) * 480 + 10))
        sheet.save(ROOT / f"contact-sheet-{locale}.jpg", quality=92)


if __name__ == "__main__":
    render()
