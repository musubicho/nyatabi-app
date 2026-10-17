#!/usr/bin/env python3
# /// script
# dependencies = ["Pillow", "numpy"]
# ///
import argparse
import hashlib
import importlib.util
import json
import re
from pathlib import Path
import subprocess
import tempfile

from PIL import Image

ROOT = Path(__file__).resolve().parents[4]
HERE = Path(__file__).resolve().parent
CAPTURES = ROOT / "metadata/screenshots/1.1.0/2026-10-18/captures"
CAPTURE_OVERRIDES = {"zh-Hans": ROOT / "metadata/screenshots/1.1.0/2026-10-18-zh-kansai/captures"}
WORDMARKS = ROOT / "App/Resources/Assets.xcassets"
SUFFIX = {"en-US": "", "ja": "-ja", "zh-Hans": "-zh-Hans"}
ART = ROOT / "metadata/headers/1.0/2026-10-14/nyatabi-app-store-header-5244x2950.png"
CAT = ROOT / "App/Resources/LedgerCat.icon/Assets/musubi-cat.png"
COMPOSE = Path.home() / "git/innei-repo/SKILL/skills/content/product-visuals/scripts/compose.py"
BEZEL = Path.home() / ".cache/product-visuals/bezels/iphone-17-pro-silver-portrait.png"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
FONTS = Path.home() / "git/innei-repo/nyatabi-promo/public/fonts"
LOCALES = ("en-US", "zh-Hans", "ja")

COPY = {
    "en-US": {"brand": "Nyatabi", "title": "Plan the trip.\nSplit the bill.", "font": "'Nyatabi Rounded', sans-serif", "size": 124},
    "zh-Hans": {"brand": "喵旅", "title": "排好行程，\n分清每笔账", "font": "'Nyatabi Rounded CN', sans-serif", "size": 136},
    "ja": {"brand": "にゃ旅", "title": "旅の計画も、\n割り勘も", "font": "'Nyatabi Rounded', sans-serif", "size": 128},
}

FACES = "".join(
    f"@font-face{{font-family:'{family}';font-weight:{weight};src:url('{(FONTS / file).as_uri()}')}}"
    for family, weight, file in (("Nyatabi Rounded", 700, "ZenMaruGothic-Bold.ttf"),
                                 ("Nyatabi Rounded CN", 700, "ResourceHanRoundedCN-Bold.ttf"))
)
PAPER = "radial-gradient(ellipse at 50% 30%, #fffaf2 0%, #f5eee4 62%, #ece3d6 100%)"

ASSETS = {
    "search-results": {"size": (3840, 2560), "phones": ["01-receipt", "02-ai-plan", "03-footprints"]},
    "event-card": {"size": (3840, 2160), "phones": ["03-footprints"]},
    "event-details": {"size": (2160, 3840), "phones": ["04-share-card"]},
}


def load_visuals():
    spec = importlib.util.spec_from_file_location("product_visuals", COMPOSE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def wordmark(locale):
    letters = (WORDMARKS / f"Wordmark.imageset/wordmark{SUFFIX[locale]}.svg").read_text().strip()
    dot = (WORDMARKS / f"WordmarkDot.imageset/wordmark-dot{SUFFIX[locale]}.svg").read_text().strip()
    head = re.sub(r' width="[^"]*" height="[^"]*"', "", re.match(r"<svg[^>]*>", letters).group(0))
    inner = lambda svg, color: re.sub(r"^<svg[^>]*>|</svg>$", "", svg).replace('fill="#000000"', f'fill="{color}"')
    return head.replace("<svg ", '<svg style="display:block;height:112px;width:auto" ') + inner(letters, "#29251F") + inner(dot, "#C23B22") + "</svg>"


def frame(visuals, work, locale, slide, height):
    capture = CAPTURE_OVERRIDES.get(locale, CAPTURES) / locale / f"{slide}.png"
    phone = visuals.scale_to_height(visuals.frame_device(BEZEL, capture, top=True), height)
    shadow, offset = visuals.contact_shadow(phone, blur=45, opacity=0.24, spread=0.86)
    phone_path = work / f"{locale}-{slide}-{height}.png"
    shadow_path = work / f"{locale}-{slide}-{height}-shadow.png"
    phone.save(phone_path)
    shadow.save(shadow_path)
    return {"src": phone_path.as_uri(), "shadow": shadow_path.as_uri(), "w": phone.width, "h": phone.height,
            "sx": offset[0], "sy": offset[1], "capture": capture,
            "sha256": hashlib.sha256(capture.read_bytes()).hexdigest()}


def phone_html(phone, left, top, z=1):
    return (f'<div style="position:absolute;left:{left}px;top:{top}px;width:{phone["w"]}px;height:{phone["h"]}px;z-index:{z}">'
            f'<img src="{phone["shadow"]}" style="position:absolute;left:{phone["sx"]}px;top:{phone["sy"]}px">'
            f'<img src="{phone["src"]}" style="position:absolute;left:0;top:0;width:{phone["w"]}px"></div>')


def search_page(visuals, work, locale):
    copy = COPY[locale]
    shots = [frame(visuals, work, locale, slide, 1680) for slide in ASSETS["search-results"]["phones"]]
    gap = 56
    start = 3840 - 170 - sum(p["w"] for p in shots) - gap * (len(shots) - 1)
    phones = ""
    for phone in shots:
        phones += phone_html(phone, start, (2560 - phone["h"]) // 2)
        start += phone["w"] + gap
    title = copy["title"].replace("\n", "<br>")
    body = (f'<div style="position:absolute;left:230px;top:600px;width:1100px">'
            f'<img src="{CAT.as_uri()}" style="width:440px;margin-left:-30px">'
            f'<div style="margin-top:44px">{wordmark(locale)}</div>'
            f'<h1 style="margin:40px 0 0;font:700 {copy["size"]}px/1.25 {copy["font"]};font-feature-settings:\'palt\';color:#29251f;white-space:nowrap">{title}</h1></div>'
            + phones)
    return body, shots


def event_card_page(visuals, work, locale):
    phone = frame(visuals, work, locale, "03-footprints", 1800)
    body = (f'<img src="{ART.as_uri()}" style="position:absolute;inset:0;width:3840px;height:2160px">'
            f'<div style="position:absolute;inset:0;background:linear-gradient(90deg,rgba(245,238,228,0) 58%,rgba(245,238,228,0.55) 100%)"></div>'
            + phone_html(phone, 2620, 180))
    return body, [phone]


def event_details_page(visuals, work, locale):
    phone = frame(visuals, work, locale, "04-share-card", 2080)
    art_height = 2300
    art_width = round(5244 * art_height / 2950)
    art_left = round(1080 - art_width * 0.5)
    left = (2160 - phone["w"]) // 2
    body = (f'<img src="{ART.as_uri()}" style="position:absolute;left:{art_left}px;top:0;width:{art_width}px;height:{art_height}px">'
            f'<div style="position:absolute;left:0;right:0;top:1500px;height:800px;background:linear-gradient(180deg,rgba(245,238,228,0) 0%,#f5eee4 100%)"></div>'
            + phone_html(phone, left, 1640))
    return body, [phone]


BUILDERS = {"search-results": search_page, "event-card": event_card_page, "event-details": event_details_page}


def render(page, size, png, profile):
    subprocess.run([str(CHROME), "--headless", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
                    "--allow-file-access-from-files", "--force-device-scale-factor=1",
                    f"--window-size={size[0]},{size[1]}", f"--user-data-dir={profile}",
                    "--virtual-time-budget=8000", f"--screenshot={png}", page.as_uri()],
                   check=True, capture_output=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--locale", action="append", choices=LOCALES)
    parser.add_argument("--asset", action="append", choices=list(ASSETS))
    args = parser.parse_args()
    visuals = load_visuals()
    out = HERE / "out"
    records_path = HERE / "provenance.json"
    records = json.loads(records_path.read_text()) if records_path.exists() else {}
    with tempfile.TemporaryDirectory(prefix="nyatabi-creative-") as temp:
        work = Path(temp)
        for name in args.asset or list(ASSETS):
            size = ASSETS[name]["size"]
            for locale in args.locale or LOCALES:
                body, phones = BUILDERS[name](visuals, work, locale)
                page = work / f"{name}-{locale}.html"
                page.write_text(f'<!doctype html><html lang="{locale}"><meta charset="utf-8"><style>*{{box-sizing:border-box}}'
                                f'html,body{{margin:0;width:{size[0]}px;height:{size[1]}px;overflow:hidden}}'
                                f'body{{position:relative;background:{PAPER};-webkit-font-smoothing:antialiased}}{FACES}</style>{body}</html>')
                png = work / f"{name}-{locale}.png"
                render(page, size, png, work / "profile")
                image = Image.open(png).convert("RGB")
                if image.size != size:
                    raise ValueError(f"{name} {locale}: rendered {image.size}, expected {size}")
                target = out / locale / f"{name}-{size[0]}x{size[1]}.jpg"
                target.parent.mkdir(parents=True, exist_ok=True)
                image.save(target, "JPEG", quality=92, subsampling=0)
                records[f"{locale}/{name}"] = {
                    "file": str(target.relative_to(ROOT)), "size": list(size),
                    "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
                    "captures": [{"path": str(p["capture"].relative_to(ROOT)), "sha256": p["sha256"]} for p in phones],
                    "art": str(ART.relative_to(ROOT)),
                }
                print(target)
    records_path.write_text(json.dumps(records, indent=2, ensure_ascii=False, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
