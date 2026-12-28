---
name: verify-app
description: Use when asked to run, launch, screenshot, or visually verify the Nyatabi iOS app in the Simulator, or to reset its seeded database.
---

# Verify App in Simulator

Build → terminate → reinstall → launch → check screen with `sim-use describe-ui` → tap by accessibility label or `@N` alias → screenshot. Use `sim-use`, not `axe`: under Xcode 27 (DeviceHub) `axe tap` reports success but never reaches the app. Never guess tap coordinates; never pass `CODE_SIGNING_ALLOWED=NO`.

## Commands

```bash
cd ~/git/innei-repo/accounting-ios
S=<session scratchpad dir>                          # set this; screenshots go here
xcodegen generate                                   # Nyatabi.xcodeproj is gitignored
mkdir -p Nyatabi.xcodeproj/project.xcworkspace/xcshareddata/swiftpm && cp Package.resolved Nyatabi.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/   # pinned package versions; add -onlyUsePackageVersionsFromResolvedFile to the xcodebuild calls below
xcrun simctl list devices available | grep iPhone    # pick a booted iPhone; simulators get recreated, so look the UDID up each session
UDID=<that UDID>                                     # names can repeat, so use the UDID
DEST="platform=iOS Simulator,id=$UDID"
xcodebuild -project Nyatabi.xcodeproj -scheme Nyatabi -destination "$DEST" -derivedDataPath DerivedData build 2>&1 | grep -E "error:|BUILD"
# optional, package tests only:
xcodebuild -project Nyatabi.xcodeproj -scheme Nyatabi -destination "$DEST" -derivedDataPath DerivedData test 2>&1 | grep -E "error:|✘|✔ Test run|TEST"

xcrun simctl boot $UDID 2>/dev/null; xcrun simctl bootstatus $UDID -b
xcrun simctl terminate $UDID dev.innei.musubicho 2>/dev/null
xcrun simctl uninstall $UDID dev.innei.musubicho  # only when you need a fresh DB
xcrun simctl install $UDID DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app
xcrun simctl launch $UDID dev.innei.musubicho -debug-seed   # Debug seeds the real ledger.sqlite only with -debug-seed, and only when it has no ledger
# or launch the sample dataset: -developer.sandbox YES opens Application Support/Sandbox/sandbox.sqlite, seeded and on Pro; the Home wordmark shows a Sample chip
xcrun simctl launch $UDID dev.innei.musubicho -developer.sandbox YES
# chat page with a local provider (Debug only, no Keychain needed); Debug builds default to the cloud AI source:
SIMCTL_CHILD_AGENT_PROVIDER=openai SIMCTL_CHILD_AGENT_BASE_URL="$OPENAI_PROXY_URL" SIMCTL_CHILD_AGENT_MODEL=gpt-4o-mini SIMCTL_CHILD_AGENT_API_KEY="$OPENAI_API_KEY" xcrun simctl launch $UDID dev.innei.musubicho -debug.aiSource local

sim-use describe-ui --device $UDID                    # confirm you are on the ledger list; gives @N aliases (if it only lists the status bar, see Gotchas)
sim-use tap --device $UDID --label "日本旅行 2026.09, JPY"   # list rows are "name, currency"
sim-use tap --device $UDID --label "Ask Agent…"       # open chat / focus composer
sim-use paste --device $UDID "我们一共花了多少？"; sim-use tap --device $UDID --label "发送给饭团"
sim-use swipe --device $UDID --from 200,700 --to 200,150
xcrun simctl io $UDID screenshot "$S/activity.png" 2>/dev/null   # then Read the PNG
```

## Debug page (Debug builds only)

```bash
xcrun simctl launch $UDID dev.innei.musubicho -debug-open                    # land on the Debug page
xcrun simctl launch $UDID dev.innei.musubicho -debug-open gallery-proposal   # jump straight to one row
xcrun simctl launch $UDID dev.innei.musubicho -developer.sandbox YES -debug-open "open-trail-lab:share-card=all+seed+everyday+dots+post"   # share card: kyoto|all|year + seed, everyday, post, coastline|contours|dots|regions
xcrun simctl launch $UDID dev.innei.musubicho -developer.sandbox YES -debug-open "open-footprint-map:seed:range=24h"   # footprint map: range=24h|today|7d|30d|year|all, seed (Kyoto sample shifted to end today), day | day=YYYY-MM-DD (that day's view: timeline, day track, replay), custom (opens the date sheet), style=coastline|standard|contours|dots|regions. The seeded walk is on the days before today: `day` (today) shows only the last leg, so use day=<yesterday> for a full day track
xcrun simctl launch $UDID dev.innei.musubicho -developer.sandbox YES -debug-open "open-footprint-insights:seed:range=1"   # footprint Insights: seed (Kyoto sample this year and one year back), range=0 All Time | N = Nth year chip (1 = this year)
sim-use tap --device $UDID --id debug-open; sim-use tap --device $UDID --label Debug   # avatar menu on the ledger list
```

Row ids (also the accessibility identifiers): `gallery-balance`, `gallery-expense-row`, `gallery-proposal`, `gallery-chat`, `gallery-map-preview`, `open-local-ai`, `open-login` (full-screen sign-in page, scene by device region; `open-login:japan|shanghai|world` forces a scene; add `-account-signed-out` to see the signed-out state), `open-ledger`, `open-map`, `open-detail`, `open-ledger-settings`, `open-chat`, `open-agent-settings`, `open-sync`, `data-reset`. Picker `ai-source` switches the AI source between 云端 / 本地 / LobeHub (stored as `debug.aiSource`); cloud needs a signed-in account and a reachable server, local needs the env vars above or 本地 AI settings. There is no offline mock provider. `data-reset` wipes the real database and reseeds without reinstalling. In the sample dataset, Developer > Data has a `sample-reset` row that reseeds the sandbox only (Pro stays on).

Composer: the text field's label is the hint (`Ask Agent…`), the send button is `发送给饭团`, the attachment button `添加小票` (拍照、照片图库); manual entry is `记一笔` in the ledger header and on the home trip card.

## Simulator closed loop

`scripts/sim-e2e.sh <only-testing spec>...` runs XCUITests on a pool of three iPhone 18 Pro simulators (R21: main `2A11521C…`, `CDCD4BB6…` "Nyatabi E2E 2", `073FE645…` "Nyatabi E2E 3") against a fresh local relay with a signed-in test user. A run claims the first simulator whose lock `/tmp/musubicho-sim-e2e.<udid>.lock` is free (`SIM_E2E_UDID` forces one); if all are busy it waits and prints the holders every 30s, so up to three runs go in parallel. Simulator index N gets relay port 300N and database `relay_sim_e2e_N`; the old `/tmp/musubicho-sim-e2e.lock` still marks the main simulator busy. Each spec gets a fresh install and an empty keychain; tests read `E2E_RELAY` / `E2E_SESSION` and pass `-account-session` to sign in. DEBUG launch args: `-debug-fake-dictation` gives the composer mic a scripted transcript (SpeechTranscriber is unavailable in the Simulator, so the mic is hidden without it), the real database starts empty unless you pass `-debug-seed` (UI tests that open fixture ledgers such as 日本旅行 2026.09 need it), `-developer.sandbox YES` opens the sample dataset, `-account-signed-out` deletes the Keychain session and LobeHub token at launch. Logs and `.xcresult` land in `.superpowers/sim-e2e/` (`server.N.log`); the build runs before the claim and shares Swift packages and the compilation cache under `~/Library/Caches/musubicho/` across worktrees. `SIM_E2E_SKIP_BUILD=1` skips the build, `SIM_E2E_BUILD_ONLY=1` stops after it, `SIM_E2E_KEEP_SERVER=1` keeps the server.

## Gotchas

| Symptom | Fix |
|---|---|
| App is not on the ledger list after launch | Old process survived. `terminate` then `launch` again; re-check with `describe-ui`. |
| Tap did nothing | Coordinates missed, or you used `axe`. Use `sim-use tap --label` / `@N`; get them from `describe-ui`. |
| `describe-ui` says the app "exposed an empty accessibility tree" and lists only the status bar | `sim-use` cannot see the app on this simulator, so taps by label fail. Reach screens with `-debug-open <row id>` launches (Debug page section) instead of tapping. |
| `-developer.sandbox` / `-debug-open` ignored, real data shows | Release builds enable developer mode only under TestFlight. Build the Debug configuration. |
| Screenshots for docs or marketing | `xcrun simctl ui $UDID appearance light`, `xcrun simctl status_bar $UDID override --time 9:41 --batteryState charged --batteryLevel 100`, launch with `-AppleLanguages '(en)'`; `status_bar $UDID clear` afterwards. |
| "Apple 账户验证" dialog covers the app | `sim-use tap --device $UDID --label "以后"`, then retry. |
| Seed data missing or stale | Launch with `-debug-seed` (or `-developer.sandbox YES`); seed only runs when the DB has no ledger, so uninstall first for a fresh one. |
| `osascript` / System Events clicks | Don't. They don't reach the Simulator; `sim-use` does. |
| `No display specified` on screenshot | Harmless stderr noise. |
| Chinese text input | Use `sim-use paste`; it goes through the pasteboard and bypasses the IME. |
| App crashed | `ls -t ~/Library/Logs/DiagnosticReports/Nyatabi-*.ips \| head -1`, read `faultingThread` frames from the JSON body. |
| Build says `'v26' is unavailable` | Package platforms use `.iOS("26.0")`, not `.v26`. |

The sample dataset always has one in-progress trip, `大阪 · 在路上` (`DebugSeedLive.swift`): every sandbox launch moves its dates so today is day 3 of 5, with expenses on days 1–3 and plans later today, for checking the in-trip hero, Up next and Today on any date.

Seed data lives in `App/Sources/Features/Debug/Seed/DebugSeed.swift`; bundle id `dev.innei.musubicho`; DB at the app's Application Support `ledger.sqlite` (sample dataset: `Sandbox/sandbox.sqlite`).
