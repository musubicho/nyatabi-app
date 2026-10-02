---
name: design-system
description: Use before designing or changing any Musubicho UI — SwiftUI/UIKit screens, sheets, cells, empty states — and before drawing mockups, artifacts or design canvases of the app. Gives the app's color tokens, spacing, tiles and type so new work matches instead of falling back to stock iOS gray and white.
---

# Musubicho design system

Warm paper, one vermilion accent, system type. Never ship stock `systemGroupedBackground` gray or pure white surfaces: they read as a different app.

## Color tokens

Asset catalog colors in `App/Resources/Assets.xcassets`, exposed as generated symbols (`Color.pageBackground`, `UIColor.pageBackground`, `Color.accentColor`, `.kin`, `.matcha`).

| Token | Light | Dark | Use |
|---|---|---|---|
| `pageBackground` | `#F7F1EA` | `#111111` | Every screen and sheet background |
| `cardBackground` | `#FFFDF9` | `#1D1D1F` | Cards, list rows, search fields |
| `AccentColor` (朱) | `#C23B22` | `#FF7A5C` | Primary actions, links, the one highlighted icon per row, 清 stamp |
| `Kin` (金) | `#8A6200` | `#E0A526` | Secondary emphasis: non-trip ledgers, edit swipe action |
| `Matcha` | `#2F7D32` | `#7BD389` | Money received, success checkmarks |

Text uses system `.primary` / `.secondary` / `.tertiary`. Errors use `.red`, warnings `.orange` — not the accent. Category colors come only from `CategoryStyle.color(for:)`, symbols from `CategoryStyle.symbol(for:)`; never invent a per-screen palette for categories.

Mockups (HTML, canvas, artifacts) use the hex values above; when a mockup needs a hairline on `cardBackground` over `pageBackground`, use `#EDE4D9`, and `#6F6861` for secondary text.

## Surfaces

- Lists: `.listStyle(.insetGrouped)` + `.scrollContentBackground(.hidden)` + `.background(Color.pageBackground)` + `.listRowBackground(Color.cardBackground)` + `.listSectionSpacing(Spacing.l)`. See `ExpenseDetailView`.
- UIKit collection views: `backgroundColor = .pageBackground`, cell background `.cardBackground` (`LedgerViewController`).
- Standalone cards: `.background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))`.
- Sheets get `pageBackground` too — including the area behind custom headers and search fields, so there is no white band above the list.
- Text fields sitting on the page: `cardBackground` capsule, 44pt tall, no `.roundedBorder`.

## Spacing (`App/Sources/Shared/Spacing.swift`)

`xs 4 · s 8 · m 12 · l 16 · xl 24 · radius 16`. Use the constants, not literals.

## Icon tiles

Leading icons in rows are tinted tiles, never bare glyphs:

```swift
Image(systemName: symbol)
    .font(.footnote.weight(.semibold))
    .foregroundStyle(color)
    .frame(width: 32, height: 32)
    .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
```

`color` is the category color for categorized things, `Color.accentColor` for an app action (e.g. 在地图上选点), `Color.matcha` for done states.

## Type

- System font (SF / PingFang). Titles in rows `.body.weight(.medium)`, detail `.footnote` `.secondary`.
- Amounts and big numbers: `.system(_, design: .rounded, weight: .semibold)` + `.monospacedDigit()`.
- Empty-state headlines: `.system(.title2, design: .rounded, weight: .bold)` or `ContentUnavailableView` with an accent tile as its icon.

## Buttons

Two sets. Pick by where the button sits, never draw a custom capsule (`.plain` + padding + `Capsule()` background).

**A · Glass** — `.buttonStyle(.glass)` for the secondary action, `.glassProminent` for the primary one; default size, trailing, secondary left of primary.
- AI proposal cards in chat: 记账、行程建议、行程改动、还款、预订、新旅行 and their accepted-state 打开 buttons.
- Buttons floating over an image, map or scene (小票放大, 登录页关闭, 地图选点「使用这个地点」) and the bottom full-width primary (`ReceiptPrimaryButton`, `.controlSize(.large)`).
- Chrome that already floats: composer chip, Toast.

**B · Solid capsule** — `.bordered` / `.borderedProminent` + `.buttonBorderShape(.capsule)`.
- Inline actions inside content (重试, 不对 / 撤销, 记录还款, 小票 notice): add `.controlSize(.small)`.
- Quick actions on home / ledger cards and empty-state CTAs: default size; a neutral one uses `.tint(.primary)` or `.tint(.secondary)`.
- Settings 登录 rows.

Outside both: Apple / LobeHub provider buttons, form selection chips, the ledger filter bar, the black composer 登录 pill. Never make an inline button 44pt tall with a tinted pill background.

## Checklist before shipping a screen

1. Background is `pageBackground`, surfaces are `cardBackground` — no system gray or white anywhere.
2. At most one accent-colored element per row.
3. Row icons are 32pt tiles at 16% tint.
4. Check dark mode once: the assets flip, hardcoded colors don't.
5. Every button is set A or set B (see Buttons); no hand-drawn capsules.
