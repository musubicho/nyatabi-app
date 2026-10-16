# Xiaohongshu travel-journal concepts

Four 3:4 concept images, 1086 × 1448 pixels, made on 2026-10-16.

| Page | PNG | Self-contained SVG |
| --- | --- | --- |
| P1 — Cover | [p1-cover.png](p1-cover.png) | [p1-cover.svg](p1-cover.svg) |
| P3 — Planning | [p3-planning.png](p3-planning.png) | [p3-planning.svg](p3-planning.svg) |
| P4 — Recorded route | [p4-trail.png](p4-trail.png) | [p4-trail.svg](p4-trail.svg) |
| P5 — Spending and settlement | [p5-expense-split.png](p5-expense-split.png) | [p5-expense-split.svg](p5-expense-split.svg) |

## Brand artwork

The final SVGs embed the original paths from `App/Resources/Assets.xcassets/Wordmark.imageset/wordmark-zh-Hans.svg` and `WordmarkDot.imageset/wordmark-dot-zh-Hans.svg`. The latter uses the app's light-mode accent, `#C23B22`. No font substitution or AI reconstruction is used for the final wordmark. Path equality was checked before rasterizing the SVGs with `rsvg-convert`.

The small cream label covers the generated brand signature. The raster scene underneath was generated and edited with the built-in imagegen tool. The PNGs were exported from these final SVGs; earlier inline generations are superseded.

## References and prompts

- Real Chinese Promo screenshots: `metadata/screenshots/1.0/2026-10-13-expanded/captures/zh-Hans/`, pages `01-trip`, `02-ai-plan`, `05-spending`, `06-settle`. These use fictional demo data.
- Official mascot: `App/Widget/Resources/WidgetAssets.xcassets/Mascot.imageset/mascot@3x.png`.
- [First-pass prompts](prompts-first-pass.json).
- [Imagegen correction prompt](prompt-wordmark-correction.txt). The final vector compositing step replaces its reconstructed wordmark with the actual artwork.
- [Official wordmark preview](official-wordmark-reference.png), assembled from the two original vector layers; [SVG](official-wordmark-reference.svg).

These are visual concepts. Imagegen reinterprets the product screenshots, including some small labels; publication artwork should use the untouched original screenshots for the phone inserts. No app code was changed, built, or published.
