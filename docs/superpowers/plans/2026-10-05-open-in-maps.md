# Open in external maps — tasks

Spec (binding authority): the discussion canvas https://claude.ai/artifact/54ajtfHs63uZpZgmNZmqw2 (boards 决定与范围, the three phone mockups) plus the decisions signed off on 2026-10-05:

1. Directions opens a menu of the installed map apps (Apple Maps, Google Maps, Amap) every time. Only Apple Maps installed → open it directly, no menu.
2. Travel mode is no longer hard-coded: use the leg's chosen mode when there is one, otherwise let the map app decide.
3. Scope: one destination (from current location) and one leg (A → B). No full-day multi-stop route. Chat plan cards get nothing.
4. Coordinate systems (GCJ-02 vs WGS-84) are deferred: pass coordinates as stored.

## Global Constraints

- Worktree `~/git/innei-repo/accounting-ios-open-in-maps`, branch `feat/open-in-maps`. Commit per task. Never push, never touch `main`. Commit style `feat(scope): …`, no co-author lines.
- Zero comments by default; files ≤ 500 lines, SwiftUI views ≤ 300.
- Copy in code is English; `String(localized:)` outside `Text`. Translations in Task 4.
- UI follows `.claude/skills/design-system/SKILL.md`. Keep the existing look of every Directions button.
- LedgerKit tests: `cd Packages/LedgerKit && swift test --filter LedgerDomainTests`.
- App compile check:
  ```
  cd ~/git/innei-repo/accounting-ios-open-in-maps && xcodegen generate >/dev/null && mkdir -p Musubicho.xcodeproj/project.xcworkspace/xcshareddata/swiftpm && cp Package.resolved Musubicho.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved && xcodebuild -project Musubicho.xcodeproj -scheme Musubicho -derivedDataPath DerivedData -clonedSourcePackagesDirPath "$HOME/Library/Caches/musubicho/SourcePackages" -onlyUsePackageVersionsFromResolvedFile -destination 'platform=iOS Simulator,id=2A11521C-A47C-4442-81A6-7C86F87B1E99' build COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$HOME/Library/Caches/musubicho/CompilationCache" -quiet
  ```
  Never pass `CODE_SIGNING_ALLOWED=NO`.
- Do not commit `Musubicho.xcodeproj`, `DerivedData`, or unrelated `Localizable.xcstrings` reformatting.

## Task 1: LedgerDomain — MapsDirections URL builder

- New `Packages/LedgerKit/Sources/LedgerDomain/MapsDirections.swift`: `public struct MapsDirections: Hashable, Sendable { origin: Place?, destination: Place, mode: TravelMode? }` with `googleMapsURL` and `amapURL`.
- Google: `comgooglemaps://?saddr=<lat>,<lng>&daddr=<lat>,<lng>&directionsmode=<walking|transit|driving>`; no `saddr` without origin; no `directionsmode` without mode.
- Amap: `iosamap://path?sourceApplication=Musubicho&dlat&dlon&dname&dev=0` + `slat&slon&sname` with origin + `t` (car 0, transit 1, walk 2) with mode.
- Test first in `Packages/LedgerKit/Tests/LedgerDomainTests/MapsDirectionsTests.swift`: destination only, origin + mode, non-ASCII names encoded.
- Expected: tests fail before the file exists, pass after.

## Task 2: App — MapsApp launcher and the three existing entries

- `project.yml`: `LSApplicationQueriesSchemes: [comgooglemaps, iosamap]` (placed after `CFBundleURLTypes`).
- New `App/Sources/Shared/MapsApp.swift`: `enum MapsApp { apple, google, amap }` with `name`, `installed`, `open(_:)` (Apple through `MKMapItem.openInMaps` / `MKMapItem.openMaps(with:[origin, destination])`), `uiMenuElements(_:)`; SwiftUI `DirectionsMenu` (Button when one app, Menu otherwise).
- Replace: `ExpenseDetailPlaceSection.navigate` (mode nil), `HomeViewController.navigate(to:)` + `UpNextRow` (mode nil; menu on the button), `JourneyPlanDetails` actions (leg mode). Delete `Place.openDirections`.
- Expected: compile check passes; `grep -rn "openInMaps" App/Sources` only in `MapsApp.swift`.

## Task 3: App — new entries

- `MapPreviewCard`: a round Directions button beside the place title (single and multi layouts), mode nil.
- `JourneyLegMenu` (SwiftUI) and `JourneyLegMenu.uiMenu` (map chip): an inline "Navigate This Leg" section listing installed apps; origin = `leg.from.place`, destination = `leg.to.place`, mode = `model.mode(leg)`; hidden when either place is nil.
- Expected: compile check passes.

## Task 4: Localization and visual check

- `scripts/check-l10n.sh --sync`, add zh-Hans and ja for new keys until `l10n ok`.
- Simulator: expense detail Directions, trip map leg menu, ledger map card — screenshots.
- Expected: `l10n ok`; screenshots show the menus.
