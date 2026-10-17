# 1.1.0 App Store screenshot deck

Ten slides per locale (en-US Nyatabi, zh-Hans 喵旅, ja にゃ旅). Each slide is its own numbered file, and no slide number is drawn on the artwork, so the same images can be reordered for custom product pages. Nothing here was uploaded to App Store Connect.

- `out/<locale>/`: 1206 × 2622 JPEGs (6.1" display, `IPHONE_61`).
- `out-large/<locale>/`: 1320 × 2868 JPEGs (`IPHONE_67` / `IPHONE_69`).
- `captures/<locale>/`: native iPhone 17 Pro / iOS 27.2 simulator framebuffers with fictional PromoSeed data.
- `deck.json`, `slide.html`: the headlines and the template used for this render. `capture.sh` reruns the captures on a new task-owned simulator (`capture.sh <udid> [locale] [slide]`).
- `*-contact-sheet.jpg`: all ten slides per locale, for review.
- `provenance.json`: source SHA, binary, simulator, launch conditions, and SHA-256 of every capture and output. `worktree-changes.patch`: the uncommitted Debug-only changes in the capture build.
- `validation.json`: `asc screenshots validate` output. `render-checks.json`: headline fit and spacing measured in the rendered pages.

## Slides

| # | File | Shows | en-US | zh-Hans | ja |
|---|---|---|---|---|---|
| 1 | 01-receipt | Expense details for a receipt Musubi read: each dish and who had it, with everyone's share | Snap the receipt. / Split it by dish. | 拍下小票，/ 按每道菜分账 | レシートを撮って、/ 品目ごとに割り勘 |
| 2 | 02-ai-plan | One sentence in the trip chat; Musubi's eight-stop plan, added | Say where. / Musubi plans the days. | 说一句想去哪，/ 饭团排好每一天 | 行き先をひとこと、/ むすびが日程を組む |
| 3 | 03-footprints | By Day for a finished trip: the day's route, stops, moves and the expenses on the way | The roads you wander, / kept day by day. | 走过的路，/ 每天都替你收好 | 歩いた道を、/ 一日ずつ残して |
| 4 | 04-share-card | Share Footprint: the trip card in Post 4:5 with a map style picked | Your trip, / as a little map card. | 把足迹，/ 做成一张小卡片 | 足あとを、/ 一枚のカードに |
| 5 | 05-overview | Finished trip overview: total, categories, balance, footprint card, cities and km | Your whole trip, / at a glance. | 整趟旅行，/ 一眼看清 | 旅のぜんぶを、/ ひと目で |
| 6 | 06-day-map | Journey map for one day: numbered stops, route and travel times | Every day's route, / right on the map. | 每天的路线，/ 都在地图上 | その日の道のりを、/ 地図の上で |
| 7 | 07-group-chat | Trip group chat: photos, an @mention, reactions, a reply | Share the moment / with your companions. | 和同行的人，/ 边走边聊 | 旅の仲間と、/ その場でおしゃべり |
| 8 | 08-settle | Balances sheet at full height: who owes, two transfers settle everyone | Who pays whom, / settled simply. | 谁该给谁，/ 轻松算清 | 誰が誰にいくら、/ すっきり精算 |
| 9 | 09-spending | Trip stats: spending per person, then the category donut and list | See where / your money goes. | 钱花在哪里，/ 一看就知道 | 何にいくら使ったか、/ すぐわかる |
| 10 | 10-daily | Shared home ledger for the month: total, daily chart, what you owe, groceries | For trips, / and everyday life too. | 旅行之外，/ 日常也一起记 | 旅の日も、/ ふだんの日も |

The first three, which show in search results, read as split receipts by item, AI plans the trip, trip footprints. No headline says "free"; slide 3 shows a trip footprint and makes no claim about everyday, Fine or Watch recording.

## What changed from 1.0 (2026-10-13-expanded)

- Captured from the 1.1.0 source instead of build 173. New 1.1.0 screens: By Day footprints, the footprint share card (size and map style), and the trip group chat with photos, mentions and reactions.
- Ten slides instead of eight. Receipt split, AI plan and footprints lead; the busy overview moved to slide 5 and shows a finished trip.
- One headline per slide and no subtitle. The headline is larger (zh 100 px, ja 94 px, en 84 px on the 1206 canvas) and the phone sits higher; the folio and slide numbers are gone.
- Settle-up is the Balances sheet at its large detent, with no dimmed screen behind it. The mostly empty currency slide was replaced by spending stats.
- Every locale uses its own demo world through Debug seed changes, not by editing the simulator database: en-US Kansai (Innei, Alex, Sam), zh-Hans Bangkok (林夏, 阿杰, 思思), ja a new Japanese Kansai world (結衣, 健太, 美咲) with Japanese places, merchants, ledgers and chat.

## Capture conditions

- Source: worktree `../accounting-ios-wt-shots`, branch `assets/screenshots-1.1`, HEAD `3d438479ebfeefdbfb900866224dea84176ea743`. Its App/ and Packages/ code equals the 1.1.0 package source `23ccf5ff` except two test files. The build adds uncommitted Debug-only Promo changes (`worktree-changes.patch`); release code paths are unchanged.
- `-promo-still` changes only Debug seed data: footprints are seeded as sparse Battery Saver-style points (`coarse` moves about 700 m apart and `visit` stays) instead of dense Fine points, the read receipt gets a fixed 12:40 time, and the finished trip gets one extra shared taxi so settle-up shows two transfers.
- zh-Hans 03, 04 and 05 were recaptured in a second pass on 2026-10-18. The first Bangkok trail zigzagged and crossed the Chao Phraya in long straight lines. With `-promo-still`, Bangkok moves now follow street corners (Sanam Chai, Maha Rat, Atsadang, Ratchadamnoen, Charoen Krung, the BTS and MRT lines; `Bangkok/PromoTrail+BangkokStill.swift`). The river is crossed only by the short Tha Tien and Si Phraya ferry hops, and the Chatuchak trips share one line north. That change touches only Bangkok trail points, which appear on those three slides only. The finished-trip dates on those slides moved one day (Oct 9–13) because Bangkok's date rolled over between the two passes.
- Status bar 9:41, light appearance. en-US used 24-hour time (`-AppleICUForce24HourTime YES`). The app's trail clock drops AM/PM in 12-hour locales (13:10 shows as "01:10"), so 24-hour time keeps the By Day times readable.
- The app process time zone was set per slide (`SIMCTL_CHILD_TZ`): the trip's zone for trip slides, and America/Los_Angeles for the daily ledger so its "today" entry shows a daytime clock. Time zones are not shown in the UI.
- The Pro sample dataset was used. On the share card the "Made with Nyatabi · nyatabi.app" credit is off, which only Pro can do, so no URL appears in the artwork. Contours (en, ja) needs a network connection for terrain tiles; zh uses Coastline because the Bangkok delta has almost no contours.

## Validation

- `asc screenshots validate`: out/ × 3 locales as `IPHONE_61`, out-large/ × 3 locales as `IPHONE_67` and `IPHONE_69`. All 10/10 ready, 0 errors, 0 warnings; zh-Hans was revalidated after the second pass.
- `sips`: all 60 JPEGs are RGB with an sRGB IEC61966-2.1 profile and no alpha, at the exact sizes.
- `render-checks.json`: every headline is two lines with no horizontal overflow, images are loaded, and there are at least 125 px between the headline and the phone.
- All 30 slides were reviewed by eye on the contact sheets, plus full-size checks of CJK glyphs and the bezel/mask.

## Not verified / caveats

- The zh-Hans Bangkok maps (slides 2, 3, 5, 6) show Apple Maps' local Thai labels in the background; the pins, plans and UI are Chinese. MapKit does this, not the seed.
- The receipt photo is the existing generated English-print ramen receipt for en/ja and the Bangkok receipt for zh. It appears only below the fold on slide 1.
- Group chat photos are existing generated promo travel photos (nyatabi-promo/assets/generated), not UI.
- Not uploaded. Not checked on a physical device. The 1.1.0 TestFlight build itself was not captured: these are Debug simulator builds of the matching source.
