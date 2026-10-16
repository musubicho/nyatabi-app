# Agent notes

## Development

- The app is on the App Store, so users on older versions exist. When changing the sync protocol, table layout, stored values, or action format, keep their data and devices working: move existing local data with a new migration (never edit a migration that already shipped), and keep reading what an older app writes or sends.

## Git

- Keep history linear. Do not create merge commits. Update a branch with rebase (`git pull --rebase`). Land a branch on main by rebasing, then fast-forward. Do not `git merge`.

## i18n

- User-facing copy in code is English (String Catalog source language en). zh-Hans and ja are translations. SwiftUI `Text("…")` is extracted automatically. Everywhere else use `String(localized:)`, and in LedgerKit add `bundle: .module`. A string literal passed to a `String` parameter is not extracted; wrap it in `String(localized:)` yourself.
- After a build, run `scripts/check-l10n.sh --sync`. It syncs new keys into each `Localizable.xcstrings`, then reports keys missing zh-Hans / ja and CJK literals left in source. Fill in the translations and run it again until it prints `l10n ok`.
- Categories are stored as `CategoryPresets` ids (`food`, `lodging`, …). Display them with `CategoryPresets.displayName(for:)`.
- Text sent to the model (prompts, tool descriptions, context) is English. Terms and the assistant's name live per language in `Packages/Harness/src/prompts/glossary/<language-script>.json`.

## AI eval

- Every AI eval (a live model run, a cache-hit test, an accuracy comparison) goes in the repo. Put the script in `Packages/Harness/evals/`, the results (`summary.md` plus the raw JSON) in `Packages/Harness/evals/results/<date>-<name>/`, and register it in `evals/README.md`. Do not leave it only in a temp directory, and do not delete it after the run.
- Scripts read the model from the environment (`EVAL_MODEL`, `EVAL_BASE_URL`, `EVAL_API_KEY`; see `evals/support.ts`). Do not hardcode them. The summary records the date, the model, and the full command.
- After changing the model, a prompt, or how context is assembled, rerun the related evals as `evals/README.md` describes. Put the new results in a new directory and compare them with the previous results before drawing a conclusion.
- Google Maps Platform terms forbid storing its content. An eval that calls Google Maps (Places, Grounding Lite) saves raw rows through `withoutMapsContent` in `evals/support.ts`: place IDs, arguments, timings, usage and pass/fail only. Provider responses, model replies grounded on them, venue names and ratings go neither to disk nor to git, summaries included. Review them in the terminal during the run.

## SwiftLint

- `.githooks/pre-commit` runs SwiftLint on staged Swift files under `App/` and `Packages/`. Errors block the commit. Warnings are only reported. After editing Swift, run this yourself: `swiftlint lint --quiet --force-exclude --baseline .swiftlint-baseline.json <changed files>`.
- If it reports an error, fix the code. Do not regenerate `.swiftlint-baseline.json`, do not add `swiftlint:disable`, and do not loosen `.swiftlint.yml` to get past it. If a rule really does not fit, ask the user first.
- The baseline records only existing violations. A leftover baseline entry for a violation you happened to fix does not affect the result.

## UIKit or SwiftUI

- Every screen is a `UIViewController` shell. Navigation, sheets, and bar items go through UIKit. Choose the content inside the shell as follows.
- Use UIKit when any of these is true now or foreseeably:
  - Long or changing scrollable content: chat, a timeline, a photo grid, or any collection that needs a diffable data source or cell reuse.
  - Precise interaction: an interactive transition, custom scroll behavior, keyboard tracking, drag and drop, or the system context menu.
  - Imperative control: scrolling to a position, becoming first responder, adjusting insets, measuring layout, or many async sources each refreshing a small part of the screen.
  - A component reused in several places that will keep growing (precedent: the chat cards in `ChatCardKit`).
  - You reach for `UIViewRepresentable`, a `GeometryReader` / `PreferenceKey` workaround, `.id()` to force a refresh, or an introspect-style library to grab the underlying UIKit view. That is the signal to write it in UIKit.
- Otherwise use SwiftUI: forms and settings screens (the settings root, privacy, diagnostics), small views with little state, Debug screens, and leaf views inside UIKit that only draw text.
- If a SwiftUI screen later hits any of the conditions above, rewrite the whole screen in UIKit. Do not stack hacks inside SwiftUI.

## Icons

- `App/Resources/MusubiIcons.xcassets` is exported from the icon-workshop repo. Do not hand-edit it or draw new icons here. Change the source in icon-workshop, follow its `docs/icon-guidelines.md`, then sync the assets over.
- When new UI needs an icon, check `MusubiIcon.assetName(for:)` for a Musubi icon first. If there is none, do not drop in an SF Symbol (except glyphs on system controls and status glyphs inline with text). Draw one in icon-workshop, export the new imageset, sync it, and add the mapping in `MusubiIcon.assetNames`. If you are unsure how it should look, ask the user first.

## Agent code layout

- A tool used by one scene lives in `Packages/Harness/src/scenes/<scene>/tools/` (or in the scene file, like the `fill_*_form` tools).
- When a second scene needs it, move it to `Packages/Harness/src/tools/` in the same commit and update every import.
- Scenes never import other scenes. Shared code goes only in `Packages/Harness/src/tools/`, `src/prompts/`, or the infrastructure directories.
- `turn.ts` has no branch on a tool name or scene name. It gets the scene from `scenes/index.ts` and the tools from the scene.
