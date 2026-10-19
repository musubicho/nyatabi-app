# Duo screenshot correction — Footprints chat

This revision fixes slide **03-footprints** in en-US, zh-Hans and ja. The first deck's `shot-days` scene opened only the left Footprints timeline and left the right AI chat empty. The revised fixture runs the existing localized PromoChat question/reply flow through the real chat controller, preserving Footprints on the left.

All three scenes were recaptured on the native 2853 × 2007 Duo simulator and visually inspected. Their timelines must contain `mock-chat-complete`; capture fails if the conversation did not finish. SwiftLint and the isolated Debug build passed. The production/TestFlight binary is unchanged. The capture worktree's localized fixture strings trigger the existing source checker; catalogs have no changes and no missing translations. These fixtures are not shipped.

The complete six-image decks are rendered here for upload. Hash comparison verifies that **only three JPEGs changed**; the other 15 are byte-for-byte identical to the previous submitted deck. All three ASC size validations report six ready files, zero errors and zero warnings. Original style, bezel, typography, titles and framing are unchanged.

`render-provenance.json` records the previous deck, changed files and full fixture commit/patch. The original native captures, sources and framing prerequisites are documented in [the first deck](../2026-10-19-duo/README.md). This revision contains its own complete capture/render packet and localized contact sheets. Raw Apple bezels remain outside the repo.

The user explicitly authorized withdrawing submission `1b492068-4af6-475d-9ad7-473bc4e967a5`, replacing these three screenshots and resubmitting the same 1.2.0 (2) binary. Actual upload and replacement submission states are recorded in [the release evidence](../../../review/2026-10-19-1.2.0/README.md).
