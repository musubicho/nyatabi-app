# Current release — 2026-12-26

Nyatabi **1.2.4 (3)**, source `1140389cb939edf2e46fb370d6b0686cac8407ea`, was submitted at **11:17 Singapore** and is **Waiting for Review**, with **automatic release after approval**. Submission `598fccbc-d760-459a-9723-8a4b1d8abd58` contains the iOS App. [TestFlight CI](https://github.com/musubicho/Nyatabi/actions/runs/51887123502) and [full test CI](https://github.com/musubicho/Nyatabi/actions/runs/51887123600) passed. 1.2.3 is Ready for Distribution. [Submission evidence](review/2026-12-26-1.2.4/README.md) records the copy, review notes, App Clip experience and the remaining limits.

---

# Current release — 2026-12-25

Nyatabi **1.2.3 (4)**, source `bdfe98ebbcb81c42a389a7d23613d9b71dc04fc2`, was submitted at **00:34 Singapore** and is **Waiting for Review**, with **automatic release after approval**. Submission `52cf047d-55da-4c57-82f5-e6a79f278734` contains the iOS App. [TestFlight CI](https://github.com/musubicho/Nyatabi/actions/runs/51517405209) and [full test CI](https://github.com/musubicho/Nyatabi/actions/runs/51517405363) passed. 1.2.2 is Ready for Distribution. [Submission evidence](review/2026-12-25-1.2.3/README.md) records the copy, review notes, App Clip experience, the newly answered age rating questions and the remaining limits.

---

# Current release — 2026-10-20

Nyatabi **1.2.1 (1)**, source `3fe318e1e1a67d89f27a62981003206dfa853d05`, was submitted at **03:35 Singapore** and is **Waiting for Review**, with **automatic release after approval**. Submission `9dec45f5-9fba-45d2-9aab-9de97720f648` contains the iOS App. [TestFlight CI](https://github.com/musubicho/Nyatabi/actions/runs/39309867732) and [full test CI](https://github.com/musubicho/Nyatabi/actions/runs/39309867720) passed. The valid build is available to the existing internal TestFlight group. [Release evidence and acceptance limits](review/2026-10-20-1.2.1/README.md) and [preparation packet](releases/1.2.1/2026-10-20/README.md) record the exact source, build and saved copy.

Nyatabi **1.2.0 (2)** was manually released under the user's instruction. ASC reports **Ready for Distribution** and submission `c174886c-e3a7-4f3e-8b79-9ad1ff8f7873` is Complete. The first US, China and Japan public lookups still returned 1.1.0, so public propagation is tracked separately in [the release evidence](review/2026-10-20-1.2.0-release/state.json).

The saved English name is **Nyatabi: AI Travel Planner**, subtitle **Group trips & split expenses**, and the approved keyword list uses **97/100 bytes**. Three localized release notes cover trip Live Activities, clearer Footprint Insights and historical dates, and the Siri guide. All six localization files were read back after submission and matched the intended values. The required App Clip default experience was cloned from the released version, preserving its three localizations and complete header images.

---

# Previous App Store submission — 2026-10-19

Nyatabi **1.2.0 (2)**, source `bdf3ed8508ad459010a2b17a6224479cd47f670f`, was resubmitted at **15:03 Singapore** and is **Waiting for Review**. Submission `c174886c-e3a7-4f3e-8b79-9ad1ff8f7873` contains the iOS App; release remains **manual**. The Xcode 27.1 build includes Duo support and six Duo screenshots in each of English, Simplified Chinese and Japanese. The final deck fixes the empty right chat on slide 03 in all three locales. Initial submission `1b492068-4af6-475d-9ad7-473bc4e967a5` was explicitly withdrawn to replace those images; it is Removed. [Submission evidence and acceptance limits](review/2026-10-19-1.2.0/README.md) and [source index](release-index.json) record both submissions and the exact build/CI identities. Public 1.1.0 is the changelog baseline.

The previous **Footprints first** screenshot A/B test is preserved as **Draft**, not submitted: ASC rejects staging the app while the test is staged, and rejects starting the test while an app version is added for review. The live message says to wait until the app is published or remove the app from review.

---

# Current App Store submission — 2026-10-14

The user reaffirmed the complete pricing table: App Lifetime **$14.99, no added AI points**; App + AI Bundle **$59.99, 10,000 points once**; subscriptions **$3/month or $30/year, 600 points every month**; point packs **500/$2.99 and 1,500/$7.99**. Both buyouts own identical local App features; only an active subscription adds extra online quotas.

Code and assets are in [the release packet](releases/1.0/2026-10-14-buyout-and-600/README.md). Canonical `version/1.0/` descriptions match the saved EN/ZH/JA ASC fields. At **16:03 Singapore on October 14**, ASC confirmed **8 Items Submitted**, all **Waiting for Review**, submission `0a61fd1c-bb7c-4c53-af6a-5445d3936fed`: iOS 1.0 / **build 180** (`0.1.0`, source `5f9d9710`), four IAPs, two subscriptions and their group. The assigned Header asset is also Waiting for Review as an automatic dependency of the App version. All six prices, 600-point subscription descriptions and new purchase review screenshots are saved. [Live state and verification](review/2026-10-14-buyout-and-600/live-state.json) record exact IDs and remaining acceptance limits. Old review `7ef36041-95ed-41a0-849c-3edee42791e2` is Removed. Release remains manual; this is not approval or public release.

Images/videos are local artifacts and remain ignored by git. Public copy, scripts, manifests and written evidence are tracked. No reviewer credentials or private contact fields belong here.

---

# App Store materials — 2026-10-13

Prepared and submitted in the user's existing Chrome App Store Connect session for Nyatabi, app `6816475346`, iOS version `1.0`. The latest TestFlight build **173** (`0.1.0`, commit `d6a7c22`) is attached. At **20:40 Singapore on October 13**, ASC confirmed **7 Items Submitted**, all **Waiting for Review**, submission `61074100-d541-4e14-9a49-f4746fd5d0a0`. Release remains manual. See [the submission evidence and remaining operational items](review/2026-10-13/README.md).

- Existing English, Simplified Chinese and Japanese app information and version copy were read and preserved. Canonical public fields are in `app-info/` and `version/1.0/`; reviewer credentials and private contact fields are excluded.
- The expanded pass replaced the original English screenshots and expanded **all three locales to 8 designs each**. Each deck covers the trip overview, AI planning, daily map, receipt, spending, settlement, currencies and daily ledger. All three were uploaded to **iPhone with Dynamic Island (medium display)** at 1206 × 2622 and **large display** at 1320 × 2868: 48 uploaded JPEGs across six sets. Original English/Chinese captures are archived in the expanded output folder; removed ASC assets remain in the Asset Library.
- English and Chinese App Previews were uploaded to the same device slot. Each is 29.8 seconds, 886 × 1920, H.264 High Level 4.0, 30 fps, with stereo 48 kHz AAC. The upload slots showed **1 of 3 App Previews**. Both processed ASC videos loaded with `readyState: 4`, duration `29.869333` seconds and no media error; full-length playback was not checked. Japanese inherits the English preview.
- Chrome displayed **8 of 10 App Screenshots** in each of the six expanded sets. After reloading ASC, all 48 screenshot thumbnails loaded, in the intended order, and the English/Chinese videos remained present. `screenshots/1.0/2026-10-13-expanded/asc-saved-checks.json` records the saved state; screenshots and contact sheets are alongside it.

The screenshot sources use fictional PromoSeed data on a task-created iPhone 17 Pro / iOS 27 simulator. Japanese demo ledger, merchant and place names were translated only in that simulator's sandbox database. The app's existing Debug build was used; no app source was changed or rebuilt. The dedicated simulator and local rendering server were removed/stopped after capture.

`screenshots/1.0/2026-10-13/` preserves the initial four-image pass. The current decks are in `screenshots/1.0/2026-10-13-expanded/`. `prepare_frames.py` uses the requested product-visuals skill's screen mask, island handling, premultiplied resize and contact shadows. Official raw Apple bezel resources stay in `~/.cache/product-visuals/`; none are included here. The companion app-store-listing workflow supplies the portrait headline layout because product-visuals' app-store-set recipe is a stub.

The existing full English and Chinese promotional videos remain untouched in `nyatabi-promo/out/Full.mp4` and `nyatabi-promo/out/zh/Full-zh.mp4`. Their 139.968-second, 60 fps sources were edited into one preview per locale using cuts 6–14 seconds (planning), 60–68 (receipt), 96–107 (overview and settlement), and 136.5–139.3 (closing card). The original soundtrack's first 29.8 seconds is retained with a final one-second fade. Frames were proportionally scaled and padded, without cropping or stretching.

Validation: `asc metadata validate --dir ./metadata --subscription-app --output table` reported **0 errors, 0 warnings**. The listing skill's copy validator passed. The expanded decks were visually inspected, checked for exact dimensions, RGB/sRGB and no alpha, and passed `asc screenshots validate` for both display types. Both preview files passed ffprobe assertions for duration, resolution, frame rate, video level, stereo audio and size. `git diff --check` passed. The readiness pass verified published App Privacy and active commercial agreements, added three localized Apple Watch screenshots and completed App Clip metadata. The landing privacy policy and terms were corrected in all three locales, deployed from commit `e04451d`, and checked live before final submission. ASC now shows the app, five purchase products and their subscription group as **Waiting for Review**. Business-information gaps remain; this is not a claim of complete live TestFlight acceptance.

Apple reference: [App preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/).
