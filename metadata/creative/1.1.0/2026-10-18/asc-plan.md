# App Store Connect plan · 1.1.0 asset refresh · 2026-10-18

Approved scope (user, 2026-10-18): withdraw the 1.1.0 submission, replace its screenshots and previews, resubmit the same build; create the In-App Event, custom product pages and the product page test as drafts only, never submitted.

App `6816475346`, version `1.1.0` (`f09a7095-297e-420f-b2cc-8bbd966385c4`), build `1.1.0 (1)` (`e11d416c-f3f3-47c5-9a8a-94898a8c1a56`), submission `b52be4c8-e99a-45bf-bca8-60f9984978d8`. CLI profile `moeru` (MOERU AI LTD).

## Resubmission

1. `asc submit cancel` for `b52be4c8`; wait until the version is editable.
2. Per locale: delete the 8 old `APP_IPHONE_61` and `APP_IPHONE_67` screenshots, upload the 10 new ones from `metadata/screenshots/1.1.0/2026-10-18/out/<locale>` (IPHONE_61) and `out-large/<locale>` (IPHONE_67). Watch screenshots stay.
3. Per locale: delete the old preview, upload `metadata/previews/1.1.0/2026-10-18/nyatabi-preview-<locale>.mp4` to the Dynamic Island slot, poster frame `00:00:03:00` once processing completes. ja gets its own preview for the first time.
4. Upload `metadata/creative/1.1.0/2026-10-18/out/<locale>/search-results-3840x2560.jpg` to the Asset Library and place it as the Search Results asset for the version, per locale. Header stays.
5. Re-read every set and preview, then resubmit the same build with manual release unchanged.

## In-App Event (draft)

Badge `MAJOR_UPDATE`, purpose `ATTRACT_NEW_USERS`, no cost. Dates are placeholders until 1.1.0 is released: publish 2026-10-25, start 2026-10-25, end 2026-11-23 (31 days max). Media: `event-card-3840x2160.jpg` (card) and `event-details-2160x3840.jpg` (details) per locale.

| Locale | Name (≤30) | Short description (≤50) | Long description (≤120) |
| --- | --- | --- | --- |
| en-US | Trip Footprints for Everyone | Keep your trip's route in Battery Saver mode | During your travel dates, every account can record its route in Battery Saver mode. Back home, turn it into a map card. |
| zh-Hans | 旅行足迹，人人可记 | 旅行日期内，用省电模式记下走过的路 | 旅行日期内，所有账号都能用省电模式记录足迹。回到家，挑一段日子，做成一张足迹小卡片。 |
| ja | 旅の足あと、みんなで記録 | 旅行日程中は省電力モードで足あとを記録 | 旅行日程中は、どのアカウントでも省電力モードで足あとを記録できます。帰ったら地図カードにして残せます。 |

The copy avoids "free" as a headline claim; Battery Saver trip recording during trip dates is the only free recording mode.

## Custom product pages (draft)

Screenshots: the large set (`out-large/<locale>`, IPHONE_67) in the order below. Promotional text per locale.

| Page | Order | en promotional text | zh-Hans | ja |
| --- | --- | --- | --- | --- |
| Split the bill | 01 08 09 07 02 05 06 03 04 10 | Snap a receipt, tell Musubi who skipped what, and the split follows the dishes. Settle up in a few taps when the trip is over. | 拍下小票，告诉饭团谁没点什么，按菜分好账。旅程结束，几步就结清。 | レシートを撮って、誰が何を頼まなかったかをひとこと。品目ごとに割り勘して、旅の終わりにすっきり精算。 |
| Trip planner | 02 06 05 07 01 08 03 04 09 10 | Tell Musubi where, how long and who's coming. It drafts each day, puts the stops on the map, and bookings land on the right day. | 告诉饭团去哪、几天、和谁，它会排好每一天，把每一站放到地图上，订单也落在对的那天。 | どこへ、何日、誰と。むすびが毎日の予定を組んで、立ち寄り先を地図に並べます。予約もその日の予定に。 |
| Footprints | 03 04 06 05 02 01 07 08 09 10 | Your route keeps itself during the trip. Replay it day by day, then turn it into a little map card to share. | 旅行途中，走过的路自己记下来。按天回放，再做成一张足迹小卡片分享出去。 | 旅のあいだ、歩いた道が足あとに。日ごとに振り返って、小さな地図カードにして共有できます。 |

Each page later gets its own Apple Ads ad group or campaign link; keywords are not changed here.

## Product page optimization (draft)

Test "Footprints first", 30% traffic, one treatment: screenshots in the order 03 04 01 02 05 06 07 08 09 10 (large set, all three locales). Control is the new default order. It cannot start until 1.1.0 is live.
