# iPhone Duo: two-page main layout

Discussed and confirmed 2026-10-18. Board: [Duo Main Layout](https://claude.ai/artifact/VkfWFvmDdmCFa12Dyvhoky) (option C chosen; rows A and B were rejected). Spike measurements are in "Transitions (measured)". Prior work: `docs/superpowers/specs/2026-10-18-duo-onboarding-design.md`, and lody-ios `docs/iphone-duo.md` with `docs/superpowers/specs/2026-10-17-wide-layout-design.md`. Parts marked **(builder's call)** are the implementer's to decide; everything else was decided by the user.

## Background

On the unfolded Duo (inner display 951×669pt in landscape), every screen except Onboarding shows the phone layout stretched across both halves: Home's hero card, the trip summary card, and day maps run across the fold at x 455.5–495.5. The UI isn't broken, but it is awkward to use (user feedback: "交互不友好"). The app has one `NavigationController` stack (`SceneDelegate.swift:54`, `:91`) and no wide-screen handling anywhere (no `UISplitViewController`, `horizontalSizeClass`, or `viewWillTransition`).

## Goals

1. On the unfolded Duo in landscape, Home fills both pages, and a trip (any ledger) opens as two pages: **the ledger page on the left and that ledger's AI chat on the right**. Saying "lunch 35" on the right shows the expense landing in the ledger on the left.
2. Things opened from the ledger page or the chat that are "view one thing" pages (expense detail, receipt result, group chat, and so on) open in the right page, on top of the chat. Closing or going back returns to the chat.
3. Folding, unfolding, rotating and half-folding never lose what you were looking at. After folding, the outer display shows **the page that was on the right** (chat, or whatever is pushed over it), and back from there goes to the ledger page, matching the phone's order.
4. The folded Duo, the unfolded Duo in portrait, and ordinary iPhones keep a single column that behaves like the phone app today.

## Non-goals

- iPad, changing `TARGETED_DEVICE_FAMILY`, or iPhone orientation support.
- Redesigning the screens themselves. Ledger, chat, expense detail and the rest move into panes as they are.
- Hinge-angle effects.
- Multiple windows or scenes.

## Anti-goals (a failure even if it works)

- Any layout branch on "is Duo" or the device model. Layout follows window size and the arrangement API only.
- A phone screen stretched across the inner display.
- Bar buttons, the composer, or other fixed chrome sitting on the fold.
- Losing the open ledger, the chat draft, a pushed page, or an open sheet because the device folded, unfolded or rotated.
- An ordinary iPhone looking or behaving differently from today.

## Layout modes (decided)

| Mode | When | Layout |
|---|---|---|
| **Spread** | The window is wider than tall (the unfolded Duo in landscape, including half-folded) | Home spread, or ledger \| right stack |
| **Stack** | Every other case: the unfolded Duo in portrait, the outer display, ordinary iPhones | Today's single navigation stack |

The app is portrait-only on iPhone, so "wider than tall" only happens on the Duo's inner display. In portrait the inner display stays a single column. There's no window-wide cap: bars, backgrounds and maps stay full width, and only the card lists on Home and the ledger page cap their content at a readable width, centered (the board uses 560pt) **(builder's call: the exact cap, and which other screens get one)**.

### Spread: Home (board C1)

Home fills both pages. The left page holds the hero card, "Going somewhere?" and the composer; the right page holds Trips, Ledgers, Done and Recent chats. The avatar and + buttons go in the vertical bar. Nothing interactive sits on the fold. **(builder's call: the exact split of Home's sections between the pages)**

**Pages opened from Home (decided: board H1).** Home's right page is a navigation stack with the lists at its root. A chat not tied to a ledger (sent from Home's composer, a recent chat, All chats), Done ledgers, Join Nearby, and Ledger Settings from a row's menu push onto that right stack; back returns to the lists. A ledger chat opened without its ledger page (a recent chat, share import) opens that ledger's spread instead, with the ledger page on the left and the chat on the right, so each ledger's chat has one place (decided 2026-10-18, after review); unfolding a phone stack `Home → ledger chat` gives the same spread. The hero card stays on the left. While a chat is on Home's right page, Home's composer hides so the chat's composer is the only one. Sending from Home's composer to a ledger opens that ledger's spread with the message landing in the chat on the right. Folding Home with a page on its right stack gives the phone stack `Home → [right-stack pages]`; unfolding splits it back the same way.

### Spread: a ledger (board C2, C3)

- **Left page:** `LedgerViewController` in its own navigation stack. Pushes from it (past days, stats, settings, members, invite, by-day recap) slide within the left page. It needs its own back button to Home, because the outer bar is hidden while the spread is shown.
- **Right page:** a navigation stack whose root is `ChatViewController(ledger:)`. The ledger page's own composer is hidden while the chat is beside it, so the chat composer is the only one.
- **Opens in the right page, pushed over the chat:** expense detail (today a sheet from the ledger page, a push from chat), receipt result, group chat, and pages that expense detail pushes today (its place map, its journey). Tapping a different item while one is open replaces what is over the chat, animated as a push (`setViewControllers([chat, new], animated: true)`). Tapping the item already shown does nothing.
- **Opens as a full spread** (pushed over the whole ledger spread from Home's stack): the journey map, the ledger map, the plan route map, and the trip replay. Map pages lay out as panel \| map (board, "地图页"): the persistent bottom panel becomes the left page, and the map the right page.
- **Stays a sheet or a full-screen cover, as today:** expense form, plan form, create ledger, settle up, month picker, share itinerary, Settings and its sub-pages, memory, the receipt camera, paywalls, receipt preview.
- **A chat card that points to another ledger** opens that ledger's spread as a full-spread push. A card for the ledger already open does nothing beyond showing the ledger page **(builder's call: whether to scroll to the item)**.
- **"Open the ledger at this date" pushes** (expense detail's journey row, receipt result, booking cards, group-chat location) move the left ledger page to that date instead of pushing a second ledger page **(builder's call)**.
- **Maps from inside the right page** (expense detail's place map) open as a full spread like every other map, never as a narrow map in the right page **(builder's call)**.
- **Maps without a panel** (plan route map, trip replay) run across both pages. Map content may cross the fold, but their controls stay off it. The trip replay stays a full-screen cover **(builder's call)**.
- **A page opened from a full-spread map** (the ledger map's expense detail; the journey map's expense sheet) pushes onto the map spread's left page, replacing the panel side, and back returns to the panel **(builder's call)**.
- **When the AI chat can't be used:** if the user needs to sign in, the right page is the chat with its existing sign-in bar. If the membership is read-only, the chat shows its history without a composer. If AI is turned off, the right page shows the group chat for a shared ledger, and otherwise an empty state with the design system's `ContentUnavailableView` pattern and a button to turn AI on **(builder's call)**.

### Stack

Exactly today's behavior and navigation, including the Home composer's fly-in into chat.

## Fold, unfold, rotate (decided: option b)

The system draws the fold animation. Our job is to map the state:

- **Spread → stack** (fold closed, or rotate to portrait): rebuild one phone stack, `Home → ledger → [left-page pushes] → chat → [right-page pushes]`. The top of that stack, which is what the right page showed, is visible. A full-spread page (a map) stays on top as itself. Home spread becomes Home.
- **Stack → spread** (unfold, or rotate to landscape): split the stack back. Everything after Home up to the first chat-side page goes to the left page; the chat and everything after it go to the right page. A stack that ends at the ledger page gets a fresh chat on the right. A stack whose top is a full-spread page stays full spread over its ledger spread.
- Each pushed page declares which side it belongs to **(builder's call: how, for example a protocol or a property on the view controller)**.
- Kept across every transition: the chat composer draft, text field contents, scroll position, and presented sheets. A sheet open during the fold stays open.
- Half-folding stays in spread mode; the arrangement moves the pages apart around the fold by itself.

## Transitions (measured on the Duo simulator, 2026-10-18)

Throwaway spike: a UIKit app with `UIArrangementViewController` and navigation stacks in both pages, recorded with `simctl io recordVideo --display` and measured per frame.

| Action | Measured behavior | Use |
|---|---|---|
| Push or pop inside one page | Slides in from that page's trailing edge, about 0.48s, clipped to the page | Left- and right-page pushes |
| `setViewController(_:for:animated: true)` | No animation. The first swap left the page black for 350ms; later swaps were instant. Setting `nil` leaves the pane empty instead of widening the other one | Never use it to change pages during a session |
| `updateArrangement(_:animated: true)` between split and overlay | Jumps with no animation | Don't switch arrangements to show or hide a page |
| Push of the whole arrangement from an outer navigation stack | The spread slides in over Home in about 0.5s, with Home moving slightly behind; pop reverses it. Items from the hidden outer bar did not leak into the vertical bar | Home → ledger spread, ledger spread → full-spread maps |
| Fold closed | `viewWillTransition` duration 0, not animated. On the inner display, the left page blurs and darkens as it folds onto the sharp right page; the outer display fades in from dark in about 0.4s, already laid out. With `.split.axes(.horizontal)` the outer display shows only the primary page, and the secondary stays alive (`isHidden == true`) | Rebuild the stack inside this resize; the system hides the swap |
| Unfold to flat | Duration 0. The inner display fades in from dark in about 0.4s | Split the stack inside this resize |
| Half-fold | The pages move apart around a 40pt gap (455.67 \| 40 \| 455.33), animated over about 0.33s by the arrangement under a system blur; unfolding to flat reverses it | Nothing to do |
| Fully flat | Pages meet at 475.67pt with no gap; the fold is inactive, and the safe area does not include it | Add about 20pt of margin on each page's inner edge so content doesn't sit on the fold |

## Constraints

- Every screen stays a `UIViewController` shell (AGENTS.md). Navigation, sheets and bar items stay UIKit.
- The window root stays a `UINavigationController`: `WidgetRoute`, `ClipHandover` and `JoinCoordinator` cast `rootViewController` to it (`SceneDelegate.swift:123`, `:133`, `:209`), and `NavigationController.pushViewController` (`:228`) gates locked ledgers. Home stays its root, and the ledger spread is pushed onto it.
- Bar items use navigation-controller bars, so they move into the vertical bar. No custom `UINavigationBar` or `UIToolbar`. lody found that hidden bars' items still render in the vertical bar, so a hidden outer bar must carry no items.
- `UIArrangementViewController`, `UIHingeInteraction` and `reservedRegions` exist only in the iOS 27.1+ SDK. Guard them as onboarding does:

  ```swift
  #if compiler(>=6.4.2)
  if #available(iOS 27.1, *) { … }
  #endif
  ```

- **Release SDK (decided):** no fallback split. A build without the 27.1 SDK compiles the guarded code out and stays in stack mode everywhere, including the unfolded Duo. The two-page layout reaches users once CI builds with a release Xcode that has the 27.1+ SDK. App Store builds can't use beta Xcode.
- Never pass `CODE_SIGNING_ALLOWED=NO`. After editing Swift, run `swiftlint lint --quiet --force-exclude --baseline .swiftlint-baseline.json <changed files>`. New copy goes through the String Catalog and `scripts/check-l10n.sh --sync`.

## Verification

- Debug deeplinks (`-debug-open open-ledger`, `open-chat`, `open-map`, `open-detail`, plus new ones the builder needs) open each case on the Duo's inner display, because simulator taps don't reach it. Screenshots: `xcrun simctl io <udid> screenshot --display 3` (inner) and `--display 1` (outer).
- On the Duo simulator: Home spread, ledger spread, expense detail over the chat, a map spread, unfolded portrait, fold and unfold with an expense pushed on the right and a chat draft typed, half-fold, and fold with a sheet open. Folding and rotating are done by hand in DeviceHub.
- On an ordinary iPhone 18 Pro: Home, ledger, chat and expense detail look and behave as before. Existing UI tests pass through `scripts/sim-e2e.sh`.

## Left to the builder

- How the spread container is built around `UIArrangementViewController` (`.split.axes(.horizontal)`, with a navigation stack in each page), and how it hands the stack back and forth on fold.
- How the Home composer's fly-in works in spread mode. It may fall back to a plain push.
- The inner-edge margin mechanism, widths, and animations not listed above.
