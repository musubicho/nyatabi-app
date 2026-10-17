#!/usr/bin/env python3
# /// script
# dependencies = ["Pillow", "numpy"]
# ///
import argparse
import hashlib
import html
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import tempfile

import numpy as np
from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[4]
HERE = Path(__file__).resolve().parent
COMPOSE = Path.home() / "git/innei-repo/SKILL/skills/content/product-visuals/scripts/compose.py"
BEZEL = Path.home() / ".cache/product-visuals/bezels/iphone-17-pro-silver-portrait.png"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
FONTS = Path.home() / "git/innei-repo/nyatabi-promo/public/fonts"
WORDMARKS = ROOT / "App/Resources/Assets.xcassets"
SLIDE = (1206, 2622)
LARGE = (1320, 2868)
INK = "#29251F"
ACCENT = "#C23B22"
SUFFIX = {"en-US": "", "ja": "-ja", "zh-Hans": "-zh-Hans"}
FAMILY = {"en-US": "Nyatabi Rounded", "ja": "Nyatabi Rounded", "zh-Hans": "Nyatabi Rounded CN"}

PAGE = """<!doctype html>
<html lang="{locale}"><meta charset="utf-8">
<style>
@font-face {{ font-family: 'Nyatabi Rounded'; font-weight: 900; src: url('{fonts}/ZenMaruGothic-Black.ttf'); }}
@font-face {{ font-family: 'Nyatabi Rounded CN'; font-weight: 900; src: url('{fonts}/ResourceHanRoundedCN-Heavy.ttf'); }}
* {{ box-sizing: border-box; }}
html, body {{ margin: 0; width: 1206px; height: 2622px; overflow: hidden; }}
body {{ position: relative; background: url('{background}') 0 0 / 1206px 2622px no-repeat; color: {ink}; -webkit-font-smoothing: antialiased; }}
h1 {{ position: absolute; top: 160px; left: 60px; right: 60px; margin: 0; text-align: center; white-space: pre; font: 900 {size}px/1.25 '{family}', sans-serif; font-feature-settings: 'palt'; letter-spacing: 0.01em; }}
.phone {{ position: absolute; top: 560px; left: 50%; transform: translateX(-50%); }}
.phone img {{ position: absolute; left: 0; top: 0; }}
.tag {{ position: absolute; left: 50%; bottom: 104px; transform: translateX(-50%); padding: 40px 78px; border-radius: 999px; background: rgba(255, 250, 242, 0.95); box-shadow: 0 30px 66px rgba(70, 45, 20, 0.2); }}
.tag svg {{ display: block; height: 108px; width: auto; }}
</style>
<h1>{title}</h1>
<div class="phone" style="width:{width}px;height:{height}px">
<img alt="" src="{shadow}" style="left:{shadow_x}px;top:{shadow_y}px">
<img alt="" src="{phone}" width="{width}" height="{height}">
</div>
<div class="tag">{wordmark}</div>
<script type="module">
await document.fonts.ready;
const title = document.querySelector('h1');
for (let size = parseFloat(getComputedStyle(title).fontSize); title.scrollWidth > title.clientWidth && size > 48; size -= 2) title.style.fontSize = `${{size - 2}}px`;
</script>
</html>
"""


def wordmark(locale):
    letters = (WORDMARKS / f"Wordmark.imageset/wordmark{SUFFIX[locale]}.svg").read_text().strip()
    dot = (WORDMARKS / f"WordmarkDot.imageset/wordmark-dot{SUFFIX[locale]}.svg").read_text().strip()
    head = re.sub(r' width="[^"]*" height="[^"]*"', "", re.match(r"<svg[^>]*>", letters).group(0))
    inner = lambda svg, color: re.sub(r"^<svg[^>]*>|</svg>$", "", svg).replace('fill="#000000"', f'fill="{color}"')
    return head + inner(letters, INK) + inner(dot, ACCENT) + "</svg>"


def scroll_panels(scroll_path, count):
    scroll = Image.open(scroll_path).convert("RGB")
    scale = SLIDE[1] / scroll.height
    scaled = scroll.resize((round(scroll.width * scale), SLIDE[1]), Image.LANCZOS)
    if scaled.width < SLIDE[0] * count:
        raise ValueError(f"Scroll is {scaled.width}px wide at slide height; {count} slides need {SLIDE[0] * count}px")
    return [scaled.crop((i * SLIDE[0], 0, (i + 1) * SLIDE[0], SLIDE[1])) for i in range(count)]


ROUTE_BASELINE = 0.857
ROUTE_ZOOM = 0.97


def route_y(image):
    pixels = np.asarray(image).astype(int)
    height, width, _ = pixels.shape
    red = (pixels[..., 0] > 170) & (pixels[..., 1] < 110) & (pixels[..., 2] < 110) & (pixels[..., 0] - pixels[..., 1] > 90)
    top = int(height * 0.75)
    counts = red[top:int(height * 0.95)].sum(axis=1)
    if counts.max() < width * 0.2:
        raise ValueError("No route line found in the ground band")
    peak = int(np.argmax(counts))
    window = counts[max(peak - 10, 0):peak + 11]
    rows = np.arange(max(peak - 10, 0), max(peak - 10, 0) + len(window))
    return top + float((rows * window).sum() / window.sum())


def panel_images(folder, count, centering):
    panels = []
    for index in range(count):
        image = Image.open(folder / f"panel-{index + 1:02d}.png").convert("RGB")
        crop_height = image.height * ROUTE_ZOOM
        crop_width = crop_height * SLIDE[0] / SLIDE[1]
        top = route_y(image) - ROUTE_BASELINE * crop_height
        if not 0 <= top <= image.height - crop_height:
            raise ValueError(f"panel {index + 1}: route too far from the baseline to align")
        left = centering.get(index + 1, 0.5) * (image.width - crop_width)
        box = (left, top, left + crop_width, top + crop_height)
        panels.append(image.resize(SLIDE, Image.LANCZOS, box=box))
    return panels


def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--scroll", type=Path, help="One long image cut into consecutive panels")
    source.add_argument("--panels", type=Path, help="Folder of panel-01.png … one image per slide")
    parser.add_argument("--deck", type=Path, required=True)
    parser.add_argument("--captures", type=Path, action="append", required=True, help="<locale>=<dir of <slide-id>.png>")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--slides", type=int, default=0, help="Render only the first N slides")
    parser.add_argument("--centering", action="append", default=[], help="<panel>=<0..1> horizontal crop position")
    args = parser.parse_args()
    if args.out.exists():
        raise ValueError(f"Refusing to overwrite {args.out}")
    deck = json.loads(args.deck.read_text())
    captures = dict(item.split("=", 1) for item in map(str, args.captures))
    centering = {int(k): float(v) for k, v in (item.split("=", 1) for item in args.centering)}
    spec = importlib.util.spec_from_file_location("product_visuals", COMPOSE)
    visuals = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(visuals)
    records = []
    with tempfile.TemporaryDirectory(prefix="nyatabi-scroll-") as temp:
        work = Path(temp)
        for locale, folder in captures.items():
            slides = deck[locale]["slides"][: args.slides or None]
            panels = scroll_panels(args.scroll, len(slides)) if args.scroll else panel_images(args.panels, len(slides), centering)
            for index, (slide, panel) in enumerate(zip(slides, panels)):
                identifier = slide["id"]
                capture = Path(folder) / f"{identifier}.png"
                background = work / f"{locale}-{identifier}-bg.png"
                panel.save(background)
                phone = visuals.scale_to_height(visuals.frame_device(BEZEL, capture, top=True), 1540)
                shadow, offset = visuals.contact_shadow(phone, blur=60, opacity=0.3, spread=0.86)
                phone_path = work / f"{locale}-{identifier}-phone.png"
                shadow_path = work / f"{locale}-{identifier}-shadow.png"
                phone.save(phone_path)
                shadow.save(shadow_path)
                page = work / f"{locale}-{identifier}.html"
                page.write_text(PAGE.format(
                    locale=locale, fonts=FONTS.resolve().as_uri(), background=background.as_uri(), ink=INK,
                    size=88 if locale == "en-US" else 96, family=FAMILY[locale], title=html.escape(slide["title"]),
                    width=phone.width, height=phone.height, phone=phone_path.as_uri(), shadow=shadow_path.as_uri(),
                    shadow_x=offset[0], shadow_y=offset[1], wordmark=wordmark(locale)))
                png = work / f"{locale}-{identifier}.png"
                subprocess.run([str(CHROME), "--headless", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
                                "--allow-file-access-from-files", "--force-device-scale-factor=1", f"--window-size={SLIDE[0]},{SLIDE[1]}",
                                f"--user-data-dir={work / 'profile'}", "--virtual-time-budget=8000", f"--screenshot={png}", page.as_uri()],
                               check=True, capture_output=True)
                with Image.open(png) as image:
                    if image.size != SLIDE:
                        raise ValueError(f"{locale}/{identifier}: Chrome rendered {image.size}")
                    rgb = image.convert("RGB")
                    for name, size in (("out", SLIDE), ("out-large", LARGE)):
                        target = args.out / name / locale / f"{identifier}.jpg"
                        target.parent.mkdir(parents=True, exist_ok=True)
                        (rgb if size == SLIDE else ImageOps.fit(rgb, size, Image.LANCZOS)).save(target, quality=93)
                records.append({"locale": locale, "id": identifier, "panel": index, "capture": str(capture),
                                "captureSha256": hashlib.sha256(capture.read_bytes()).hexdigest()})
                print(f"{locale}/{identifier}")
    (args.out / "provenance.json").write_text(json.dumps({
        "background": str(args.scroll or args.panels),
        "backgroundSha256": {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                             for path in ([args.scroll] if args.scroll else sorted(args.panels.glob("panel-*.png")))},
        "deck": str(args.deck), "slides": records}, indent=2, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
