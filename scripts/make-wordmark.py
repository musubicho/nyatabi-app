import argparse
from fontTools.ttLib import TTFont
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

parser = argparse.ArgumentParser(description="Outline a localized wordmark into a template SVG. Each --part is FONT_PATH=TEXT, drawn left to right.")
parser.add_argument("--part", action="append", required=True)
parser.add_argument("--tracking", type=float, default=0)
parser.add_argument("--fill", type=float, default=0.86, help="share of the image height the glyphs occupy, so CJK marks sit at the Latin mark's visual size")
parser.add_argument("--out", required=True)
args = parser.parse_args()

commands, xs, ys, x = [], [], [], 0.0
for part in args.part:
    path, text = part.split("=", 1)
    font = TTFont(path)
    cmap, glyphs, metrics = font.getBestCmap(), font.getGlyphSet(), font["hmtx"]
    scale = 1000 / font["head"].unitsPerEm
    for character in text:
        name = cmap[ord(character)]
        pen = SVGPathPen(glyphs, ntos=lambda value: ("%.1f" % value).rstrip("0").rstrip("."))
        glyphs[name].draw(TransformPen(pen, (scale, 0, 0, -scale, x, 0)))
        commands.append(pen.getCommands())
        bounds = BoundsPen(glyphs)
        glyphs[name].draw(bounds)
        if bounds.bounds:
            x0, y0, x1, y1 = bounds.bounds
            xs += [x + x0 * scale, x + x1 * scale]
            ys += [-y1 * scale, -y0 * scale]
        x += metrics[name][0] * scale + args.tracking

glyph_height = max(ys) - min(ys)
height = glyph_height / args.fill
top = min(ys) - (height - glyph_height) / 2
left, width = min(xs) - 4, max(xs) - min(xs) + 8
with open(args.out, "w") as file:
    file.write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{left:.0f} {top:.0f} {width:.0f} {height:.0f}" '
               f'width="{24 * width / height:.2f}" height="24"><path fill="#000000" d="{"".join(commands)}"/></svg>')
print(f"{args.out}: aspect {width / height:.2f}")
