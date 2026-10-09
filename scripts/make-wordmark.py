import argparse
import re
from pathlib import Path

from picosvg.svg import SVG

WEIGHT = 14
CJK_WEIGHT = 13

MARKS = {
    "": {
        "view_box": (-8, 12, 406, 124),
        "letters": (WEIGHT, "M0 50V100M0 70A20 20 0 0 1 40 70V100M64 50V80A20 20 0 0 0 104 80M104 50V112A16 16 0 0 1 88 128H76"
                            "M124 75A25 25 0 1 1 174 75A25 25 0 1 1 124 75M174 50V100M200 30V86A14 14 0 0 0 214 100H220M192 50H220"
                            "M240 75A25 25 0 1 1 290 75A25 25 0 1 1 240 75M290 50V100M316 20V100M316 75A25 25 0 1 1 366 75A25 25 0 1 1 316 75M388 50V100"),
        "dot": '<circle cx="388" cy="31" r="8.7"/>',
    },
    "-ja": {
        "view_box": (-10, -4, 296, 124),
        "letters": (CJK_WEIGHT, "M12 30Q6 64 12 106M44 40Q62 44 82 38M40 76Q38 100 64 100H86"
                                "M110.4 73.3L148.8 64.3Q162.9 61.8 161.6 74.6Q160.3 84.8 145 86.1M128.3 52.8L134.7 63M121.9 52.8Q129.6 81 138.6 107.8"
                                "M182 38H222M200 38Q200 84 182 108M200 60H220Q222 92 210 106M242 14L234 34M238 26H274M242 46V100Q242 108 236 108M242 72L258 64M260 44Q262 84 276 108"),
        "dot": f'<path d="M200 14L206 26" fill="none" stroke="#000" stroke-width="{CJK_WEIGHT}" stroke-linecap="round"/>',
    },
    "-zh-Hans": {
        "view_box": (-10, -4, 232, 124),
        "letters": (CJK_WEIGHT, "M6 44V90M6 44H30V90M6 88H30M42 26H98M58 14V38M82 14V38M46 50V106M46 50H94V106M46 78H94M70 50V106M46 104H94"
                                "M118 38H158M136 38Q136 84 118 108M136 60H156Q158 92 146 106M178 14L170 34M174 26H210M178 46V100Q178 108 172 108M178 72L194 64M196 44Q198 84 212 108"),
        "dot": f'<path d="M136 14L142 26" fill="none" stroke="#000" stroke-width="{CJK_WEIGHT}" stroke-linecap="round"/>',
    },
}


def outline(view_box, body):
    x, y, w, h = view_box
    source = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {y} {w} {h}">{body}</svg>'
    paths = re.findall(r' d="([^"]+)"', SVG.fromstring(source).topicosvg().tostring())
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {y} {w} {h}" width="{24 * w / h:.2f}" height="24">'
            f'<path fill="#000000" d="{"".join(paths)}"/></svg>\n')


parser = argparse.ArgumentParser(description="Outline the hand-drawn monoline wordmark into template SVGs: letters and the accent dot as separate images with one shared viewBox.")
parser.add_argument("--assets", default=str(Path(__file__).resolve().parent.parent / "App/Resources/Assets.xcassets"))
args = parser.parse_args()

for suffix, mark in MARKS.items():
    weight, letters = mark["letters"]
    stroke = f'<path d="{letters}" fill="none" stroke="#000" stroke-width="{weight}" stroke-linecap="round" stroke-linejoin="round"/>'
    for asset, name, body in (("Wordmark", "wordmark", stroke), ("WordmarkDot", "wordmark-dot", mark["dot"])):
        file = Path(args.assets) / f"{asset}.imageset" / f"{name}{suffix}.svg"
        file.parent.mkdir(exist_ok=True)
        file.write_text(outline(mark["view_box"], body))
        print(file.name, f"aspect {mark['view_box'][2] / mark['view_box'][3]:.2f}")
