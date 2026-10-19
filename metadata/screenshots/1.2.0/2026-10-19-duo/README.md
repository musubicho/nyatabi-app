# iPhone Duo screenshot edition — 2026-10-19

Six screenshots in each of en-US, zh-Hans and ja, captured from the real iOS 27.1 Duo simulator at 2853 × 2007. The deck adapts the current `1.1.0/2026-10-18-rounded` typography, cream background, headlines and contact shadows to Apple's unfolded Duo frame. No portrait screenshots were stretched or generated app interfaces substituted.

Slides: receipt, AI day planning, daily Footprints, share card, day map and group chat. The ordinary iPhone, Watch and App Preview assets remain the existing approved assets. Duo has no separate App Preview in this packet.

`deck.json` is the localized design source; `capture.sh` captures the fictional Promo scenes, and `render.py` uses Product Visuals' interior screen mask and contact shadow. Official Apple bezel assets stay in `~/.cache/product-visuals/duo/`; fonts come from the sibling `nyatabi-promo/public/fonts` directory. These resources are prerequisites for rendering and are not vendored here.

The isolated capture worktree was based on `bdf3ed8508ad459010a2b17a6224479cd47f670f`, the exact production build source. `worktree-changes.patch` preserves its Debug/Promo-only fixtures, including localized seed data and navigation through the real two-page UI. Those fixture changes are not part of the TestFlight binary. Captures use a dedicated disposable simulator; no user ledger or production account was used.

All 18 capture timelines completed without an error marker. All three `asc screenshots validate --device-type APP_IPHONE_DUO` checks passed with six ready files, zero errors and zero warnings. The three contact sheets were inspected visually. `render-provenance.json` records source, bezel, fixture patch and image hashes; `specifications.json` records the current official sizes. Image binaries remain local ignored artifacts, consistent with the existing metadata policy.

App Store Connect readback is in `../../../review/2026-10-19-1.2.0/duo-screenshots-readback.json`: after a page reload, each locale showed six thumbnails in the intended order.
