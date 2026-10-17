# Layered app icon — spec for a Codex redraw (2026-10-18)

## Why

Apple's [asset best practices](https://developer.apple.com/app-store/asset-best-practices/) ask for layered Liquid Glass icons made in Icon Composer, legible at every size from the App Store to Spotlight.

`App/Resources/LedgerCat.icon` has a single raster layer (`musubi-cat.png`, cat + flag + receipt flattened) at scale 0.78 on a solid fill. Two consequences:

- Liquid Glass has nothing to separate, so dark/tinted appearances and the parallax depth treat the whole drawing as one plate.
- At 40–58 px (Spotlight, Settings, notifications) the receipt's three grey lines and the thin flag pole turn into specks; only the face reads. See `current-sizes-180-120-58-40.png`.

The 2026-10-03 mascot decision already called for "cat head + receipt + flag on a solid background as separate transparent layers"; the shipped icon never got there.

## Deliverable from Codex

Three transparent PNGs, 1024 × 1024, same canvas and registration so they stack exactly:

| File | Content | Notes |
| --- | --- | --- |
| `layer-receipt.png` | Long receipt curling up from bottom-right | Back layer. Two thick ink lines, not three thin grey ones. |
| `layer-cat.png` | Cat head with blue cap (gold button) and vermilion bandana | Middle layer. Head about 10% larger than today; the face is what reads at 40 px. |
| `layer-flag.png` | Small vermilion pennant on a short pole, held by the paw | Front layer. Pole at least twice today's thickness, pennant larger and simpler. |

Rules:

- Ask Codex's image tool for transparent-background PNGs directly. Never key out a solid background afterwards (halos, missed enclosed gaps).
- Same character and style as today: chibi, dark-brown outline, flat cel colour with soft shading. Attach `App/Resources/LedgerCat.icon/Assets/musubi-cat.png` as the style and character reference.
- No text, no glyphs, no background, no drop shadow (Icon Composer adds shadow and glass).
- Keep everything inside the central ~80% so the rounded-square and watchOS circle masks don't clip the flag tip or receipt curl.

## Prompt

```text
Redraw this app icon character as three separate transparent-background PNG layers, 1024×1024 each, on the same canvas so they stack in perfect registration. Match the attached reference exactly: same orange tabby cat, blue cap with a gold button, vermilion bandana, chibi style, dark-brown outline, flat cel colour with soft shading.

Layer 1 (back): a long paper receipt curling up from the lower right, with two thick dark-brown lines instead of three thin grey ones.
Layer 2 (middle): the cat head with cap and bandana only, about 10% larger than in the reference, centred slightly left, happy open-mouth expression.
Layer 3 (front): the paw holding a small vermilion pennant on a short wooden pole; make the pole about twice as thick and the pennant larger and simpler than the reference.

Transparent background on every layer. No text, no background colour, no shadow. Keep all content inside the central 80% of the canvas.
```

## Assembly after the redraw

1. Put the three PNGs in `App/Resources/LedgerCat.icon/Assets/` and replace the single layer in `icon.json` with three layers in one group, back to front: receipt, cat, flag. Keep the current fill specializations (light `#F6EEDC`, dark `#2E2420`).
2. Open the `.icon` in Icon Composer, check Default / Dark / Clear / Tinted and the watchOS circle, and give the flag layer a little more depth than the receipt.
3. Recheck legibility at 40 px and 58 px against `current-sizes-180-120-58-40.png`.
4. The icon ships inside the binary, so it goes into the next build, not into the 1.1.0 resubmission.
