# Expanded App Store screenshot decks

English, Simplified Chinese and Japanese each have eight designs: overview, planning, map, receipt, spending, settlement, currencies and daily life.

- `out/<locale>/`: 1206 × 2622 JPEGs, medium Dynamic Island display.
- `out-large/<locale>/`: 1320 × 2868 JPEGs, large Dynamic Island display. The same composition is scaled proportionally, with a one-pixel background margin where needed.
- `captures/`: real iPhone 17 Pro / iOS 27 simulator framebuffers, fictional PromoSeed data. AI cards use the existing deterministic Promo scenes.
- `frames/`, `deck.json`, `slide.html`: official bezel composites and localized HTML headlines. Raw Apple bezel assets remain in the external product-visuals cache.
- `originals/`: the eight original English and eight original Chinese native captures, preserved before replacing their ASC sets.
- `*-contact-sheet.jpg`, `asc-*-saved.png`, `asc-saved-checks.json`: visual review and live ASC evidence after reloading.

All six sets were uploaded through the user's Chrome session. Each showed 8 of 10 screenshots, in numeric order, and all thumbnails loaded. English and Chinese retain their own App Previews; Japanese inherits English. No review submission was sent.

The existing app at `DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app` supplied the new captures. Japanese demo text was translated only inside the task simulator's sandbox database. Its planning slide shows the saved day agenda; its receipt slide shows recorded item shares. English's map was switched to Day 2. These final selections used Device Hub's native UI after the scripted Promo scene.

The dedicated simulator was deleted and the local HTML server stopped. To repeat the capture scripts, create a new iPhone 17 Pro simulator and replace the recorded task UDID in both scripts. The preserved captures and compositor suffice to regenerate the current designs.

Validation: all 48 JPEGs are RGB/sRGB, have exact accepted dimensions and no alpha. `asc screenshots validate` passed for every locale and display type. The HTML checks confirmed loaded images, no horizontal overflow and clear separation between copy and device. App code and production data were unchanged.
