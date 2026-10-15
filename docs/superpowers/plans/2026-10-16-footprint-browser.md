# Footprint places browser

Approved interaction: `work/footprint-proposal/index.html`.

Implementation:

- Preserve GPX segments and distinct fixes sharing a timestamp; import exact fixes idempotently.
- Index dated location evidence locally, resolve approximate candidate locations asynchronously, and separate confirmed visits, review candidates, unresolved locations, and transit.
- Derive city/country counts from actual dated evidence; retain existing check-ins through a data migration.
- Keep Footprint settings as the entry page. A Visited Places cell pushes the map browser; recording/import/privacy remain on the entry page.
- Use a UIKit map with clustered city annotations and a native UISheetPresentationController. One sheet navigation stack owns overview, city and date pages. Provide compact, medium and large detents, a system grabber, year selection, and selected-day routes only.
- Use a regular UIGlassEffect below full height and a system background at full height. Use the existing fit glyph without the decorative tile inside the glass control.
- Update annotations by stable identity during recognition. New pins drop into place with easing; removed pins lift away. Reused or renamed pins retain their presentation; Reduce Motion skips movement.
- Provide review and retry of recognition. Keep geocoding-service availability distinct from GPX parsing and evidence classification when investigating unresolved locations.
- Verify domain and persistence boundaries, app build, SwiftLint, localization, and the original PocketGeo import on the isolated GPX Review Simulator.

Existing uncommitted changes at acceptance: Localizable.xcstrings, FootprintFormat.swift, FootprintInsightsViews.swift, FootprintDataViewController.swift, MusubiMenuIcon.swift. Preserve these edits. No commit or publication requested.
