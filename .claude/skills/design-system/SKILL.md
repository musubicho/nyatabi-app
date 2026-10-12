---
name: design-system
description: Use before designing or changing any Nyatabi UI — SwiftUI/UIKit screens, sheets, cells, empty states — and before drawing mockups, artifacts or design canvases of the app. Gives the app's color tokens, spacing, tiles and type so new work matches instead of falling back to stock iOS gray and white.
---

# Nyatabi design system

Warm paper, one vermilion accent, system type. Never ship stock `systemGroupedBackground` gray or pure white surfaces: they read as a different app.

## Color tokens

Asset catalog colors in `App/Resources/Colors.xcassets` (shared by the app and the App Clip), exposed as generated symbols (`Color.pageBackground`, `UIColor.pageBackground`, `Color.accentColor`, `.kin`, `.matcha`).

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

Whether a screen or component is UIKit or SwiftUI is decided by the rule in `AGENTS.md` (UIKit 还是 SwiftUI); the styling below applies to both.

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

Two sets. Pick the set by **where the button sits**, then the variant by **what the action does**. Never draw a custom capsule (`.plain` + padding + `Capsule()` background), and never use the system `.bordered` / `.borderedProminent`.

**A · Glass**: for buttons that float above content. `.buttonStyle(.glass)` for the secondary action, `.glassProminent` for the primary one (UIKit: `.glass()` / `.prominentGlass()` via `ChatCardParts.button`). Default size, trailing, secondary left of primary.
- AI proposal cards in chat: 记账、行程建议、行程改动、还款、预订、新旅行 and their accepted-state 打开 buttons.
- Buttons over an image, map or scene (小票放大, 登录页关闭, 地图选点「使用这个地点」).
- **Every full-width button**, wherever it sits (bottom primary `ReceiptPrimaryButton`, Settings 登录 row, 清理缓存): `.glassProminent` + `.controlSize(.large)`, label `.font(.body.weight(.semibold)).frame(maxWidth: .infinity)`. A capsule stretched to full width is too flat for its height.
- Chrome that already floats: composer chip, Toast, nav bar items.

**B · Capsule**: for buttons that sit inside content (a card row, a list row, an empty state, a sheet body). `.buttonStyle(.capsule(_:))` from `Shared/CapsuleButtonStyle.swift`; UIKit `UIButton.capsule(_:small:)`. A solid fill with a soft sheen over the top half and a spring press; no border and no shadow. Size follows `.controlSize`: `.small` is 28pt high with subheadline text, default is 34pt with body text.

| Variant | Use for | Examples |
|---|---|---|
| `.primary` (accent fill, `OnAccent` text) | The one action the content is asking for, at its natural width. At most one per card or screen. | Empty-state 重试 / 登录 / 切到云端, 记住它, 再试一次 |
| `.tint` (accent 10% fill, accent text) | A single inline action that should be noticed but isn't the main ask, including undo and destructive inline actions. | Chat 重试, 撤销, 足迹条「记录」, 同行 定位, 照片 删除 |
| `.neutral` (ink 6% fill, label text) | The dismissive or secondary choice, or one next to a `.primary`. | 不对, 忘掉它, 取消, 足迹条「停止」, 倍速 |
| `.kin` (Kin 6% fill, dark 5%; pressed +4%; no sheen) | An icon-only action inside content, carrying a colored Musubi icon. Always `circle: true`. | 消费详情地点 路线 / ⋯, 同行 路线 |

- Inline actions inside a row or card use `.controlSize(.small)`; empty-state CTAs use the default size.
- Never stretch a capsule to full width; that is set A (see above).
- A pair is `.neutral` on the left, `.primary` on the right, trailing.
- Icon-only buttons pass `circle: true` (the label sets the size: a 15pt glyph gives a 28pt circle).
- Never put a Musubi icon on a system gray fill (`tertiarySystemFill` and friends): the cool gray clashes with the warm icons. An icon-only button inside content is `.capsule(.kin, circle: true)` with the colored icon.
- Disabled state comes from `.disabled(_:)`; don't fade the button yourself.

Outside both sets: Apple / LobeHub provider buttons, form selection chips, the ledger filter bar, the black composer 登录 pill, and media transport controls other than play. Never make an inline button 44pt tall.

## Icons in nav bars and menus

- Navigation bar items (`UIBarButtonItem`, SwiftUI `ToolbarItem`) use SF Symbols only, never Musubi icons: they sit next to the system back button, and a hand-drawn icon there reads as a different style.
- Menu items carry Musubi icons through the shared helpers, never a hand-picked image: UIKit `UIAction(title:musubi:attributes:)`, SwiftUI `Button(_:menuMusubi:role:)`. A non-destructive item gets the colored icon; a destructive one gets the one-color glyph, which the system tints red to match its title.

## Checklist before shipping a screen

1. Background is `pageBackground`, surfaces are `cardBackground` — no system gray or white anywhere.
2. At most one accent-colored element per row.
3. Row icons are 32pt tiles at 16% tint.
4. Check dark mode once: the assets flip, hardcoded colors don't.
5. Every button is set A (Glass) or set B (Capsule) with a variant picked by the table in Buttons; no system `.bordered` and no hand-drawn capsules.
