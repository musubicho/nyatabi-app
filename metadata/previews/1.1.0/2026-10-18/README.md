# App Previews · 1.1.0 · 2026-10-18

Prepared locally only: nothing here has been uploaded to App Store Connect.

| Locale | File | Duration | Composition | Poster frame |
| --- | --- | --- | --- | --- |
| en-US | `nyatabi-preview-en-US.mp4` | 25.30 s, 759 frames | `AppPreview` | 3.0 s (the full 8-stop plan; 13.5 s, the receipt split by dish, also works) |
| zh-Hans | `nyatabi-preview-zh-Hans.mp4` | 25.30 s, 759 frames | `AppPreview-zh` | 3.0 s (alternative 13.5 s) |
| ja | `nyatabi-preview-ja.mp4` | 25.30 s, 759 frames | `AppPreview-ja` | 3.0 s (alternative 13.5 s) |

All three are H.264 High, level 4.0, 886×1920, 30 fps, yuv420p, progressive, with stereo AAC-LC at 48 kHz. That is the portrait Dynamic Island recipe in Apple's [App Preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/). Each `.spec.json` holds the full ffprobe output, the source path and the cut. `contact-<locale>.jpg` shows one frame every 2.5 s. `first-last-<locale>.jpg` puts the last frame (left) beside the first frame (right).

Japanese now has its own preview with Japanese UI and copy. It no longer falls back to English.

## Story (muted, captions carry it)

| Stage s | Output s | Recording | en caption |
| --- | --- | --- | --- |
| 0–6.4 | 0–5.2 | `ep1-plan`, from the send tap until the plan is added | Say where you're going. Musubi plans the days. |
| 6.4–10.6 | 5.2–9.4 | `ep1-map`, day routes on the map | Every stop, mapped day by day. |
| 10.6–16.6 | 9.4–15.4 | `ep2-snap`, camera, shutter, then the receipt split by dish (the reading wait plays at 2×) | Snap a receipt. It splits by dish. |
| 16.6–20.1 | 15.4–18.9 | `ep2-trail`, the live footprint drawing itself | Your footsteps draw the trail. |
| 20.1–26.5 | 18.9–25.3 | `ep3-settle`, balances, record the repayment, "Everyone's settled up" | Settle up in a tap. Everyone's even. |

zh: 说出想去哪，饭团帮你排好每一天。/ 每一站，按天排在地图上。/ 拍下小票，按菜分好账。/ 边走边画，足迹自己记下来。/ 点一下就结清，谁也不欠谁。
ja: 行き先を伝えたら、むすびが日程を組むよ。/ 行きたい場所を、日ごとに地図で。/ レシートを撮るだけ。料理ごとに割り勘。/ 歩いた道が、そのまま足あとに。/ タップで精算。みんなすっきり。

Every beat lasts at least 3.5 s. Beats change with a slow phone swing and a background pan, with no whip zoom. There is no intro card: frame 0 is already the plan answer with its caption. The only brand element is a small "nyatabi" wordmark at the top, present the whole time. The previews contain no URL, no Download, waitlist or other call to action, no prices, no awards and no other-platform logos. `src/story/preview.test.ts` asserts the caption rules.

## Loop

The composition renders a stage that is 1.2 s longer than the output. Output frame 0 is stage 1.2 s. In the last 1.2 s, while the settle beat holds on "Everyone's settled", stage 0–1.2 s (the opening plan shot and its caption) cross-dissolves in on top until it is fully opaque. Playback therefore ends on the frame just before the first frame.

Measured on the exported files, as the mean absolute RGB difference out of 255:

| Locale | last → first | first → second (normal motion) |
| --- | --- | --- |
| en-US | 1.71 | 0.71 |
| zh-Hans | 1.64 | 0.83 |
| ja | 4.99 | 4.31 |

In ja the plan's route map slides in during the first frames, so the opening already moves about as much as the seam does. The first/last images show the same layout, caption and screen in each pair.

Audio: the existing `bgm.wav` from 9.2308 s (section a1, on a bar line). The intro section is skipped because the level steps up 6 dB at a1. The audio fades in over 0.4 s and out over the last 1.2 s, and `preview.py` adds its own 1 s fade-out. Integrated loudness is −21.3 LUFS, with the loudest 250 ms window at −20 dBFS RMS. The loop restarts from silence into silence.

## Sources

- App: a Debug build of accounting-ios `main` HEAD 3d438479 (2026-10-18; it has not been matched against the exact 1.1.0 ASC build SHA), plus the uncommitted Debug-only Promo changes in worktree `../accounting-ios-wt-preview` (branch `assets/preview-ja`). Captured on the task-owned simulator "Nyatabi Preview JA" (iPhone 18 Pro, iOS 27.2), which was deleted afterwards.
- Recordings: `nyatabi-promo/recordings/1.1.0/{,zh/,ja/}` from `scripts/promo/record.sh --lang en|zh-Hans|ja` with `PROMO_RECORDINGS=…/recordings/1.1.0`. All three locales come from the same build, so they show the current 1.1 UI. The older Oct 12 en/zh recordings that the Full/episode videos use were left untouched. The ja files are also in `recordings/ja/` (hard links).
- Worlds: en uses Kansai (USD home, JPY trip). zh uses Bangkok (SGD home, THB trip). ja uses Bangkok with Japanese names, flights from Haneda and a JPY home ledger. Bangkok is a top destination for Japanese travellers and keeps the multi-currency story (THB trip, JPY home). Kansai would be a domestic, single-currency trip for a Japanese viewer.
- Render: `pnpm exec remotion render <AppPreview|AppPreview-zh|AppPreview-ja> out/preview/<id>.mp4 --codec=h264 --gl=angle`. The renders come out at 886×1920 and 30 fps directly.
- Export: `python3 .agents/skills/nyatabi-release/scripts/preview.py --source ../nyatabi-promo/out/preview/<id>.mp4 --out <this dir>/nyatabi-preview-<locale>.mp4 --cut 0:25.3`. Scaling and padding are no-ops because the size already matches.

SHA-256 values:
- en-US `7cfab8228c29fc0404aca0533cbff6760429f7626aa86e9831cdcee495643bd9`
- zh-Hans `1ca16fe29378c3ea1cb31f9950d0d1aa8bb99f1b5a13636e60d1bb96fb1487d2`
- ja `760c085fbe3702982b76c8df2644028f765967cf3bd5fdc32b0106faaac892b2`

## Not verified, and known nits

- Not uploaded or checked by ASC processing. No `asc` validation has been run on the video.
- Playback was reviewed through extracted frames, contact sheets and loudness numbers. Nobody listened to the files on a device, and the loop was not watched in an actual App Store autoplay.
- The recordings were made around 00:30–00:50 local time. The receipt page shows that real clock (en "Sun, Oct 18 12:47 AM", ja "10月18日(日) 0:36"), and the in-progress trip card's next plan reads 23:59. The text is small but legible. Re-record during the day if this matters.
- en and zh keep the stock English QWERTY keyboard while typing, as the old promo did. The typing happens before the cut, so it does not appear in the preview. The ja recording shows the kana keyboard.
- Music is the existing promo soundtrack (`nyatabi-promo/public/audio/bgm.wav`). Nothing new was added, so the rights are the same as for the published promo.
