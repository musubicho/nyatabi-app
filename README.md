<div align="center">
  <img src="App/Resources/LedgerCat.icon/Assets/musubi-cat.png" alt="Nyatabi" width="128">
  <h1>Nyatabi</h1>
  <p><strong>An AI travel companion for iPhone.</strong><br>Plan the trip, log every expense with a sentence or a photo, and settle up with the people who were there.</p>
  <p>
    <a href="https://apps.apple.com/app/id6816475346"><img alt="App Store" src="https://img.shields.io/badge/App_Store-Nyatabi-0D96F6?logo=appstore&logoColor=white"></a>
    <img alt="iOS 26+" src="https://img.shields.io/badge/iOS-26%2B-black?logo=apple">
    <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
    <img alt="Languages" src="https://img.shields.io/badge/i18n-en%20%C2%B7%20ja%20%C2%B7%20zh--Hans-6B7280">
    <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-blue"></a>
  </p>
</div>

Nyatabi (にゃ旅 / 喵旅) started after a trip to Japan, where keeping track of who paid for what, which booking was on which day, and how much everyone owed took more time than it should have. It is built by using it on the road: every trip turns up problems that never show at a desk, and they get fixed there.

The app is [on the App Store](https://apps.apple.com/app/id6816475346). This repository is the whole of it: the iOS app, the on-device agent, and the relay server it syncs through.

<p align="center"><img src="docs/assets/readme-screenshots.jpg" alt="Nyatabi on iPhone: home with the trip in progress, a trip ledger with its route, an expense split, and a footprint share card" width="800"></p>

## What it does

- **A trip, day by day.** Flights, stays, meals and places sit on the day they happen and on a map, and every expense hangs under the plan it belongs to.
- **Say it, snap it, or share it.** Tell Musubi, the assistant, what happened, show it a receipt or a booking, or share a screenshot or a CSV / Excel export from another app. It drafts the expense, plan or import as a card you confirm. Every screen has its own input bar, not just a chat tab.
- **Fair splits in any currency.** Split equally, by amount, by item, or treat someone. Balances and settlement are computed on the phone.
- **Travel together.** Friends join a shared ledger with a link or by holding two iPhones together. The group chat has the assistant in it, and members can pool their AI points.
- **The roads you walked.** During a trip the phone can record a trail, coloured by time of day. Afterwards you can replay the route, share a map card, export the track, or render a recap video.
- **Not only trips.** Housemates and families can keep a monthly shared ledger without the travel features.

## How it works

```mermaid
flowchart LR
  subgraph iPhone
    UI[UIKit + SwiftUI] --> Store[(SQLite / GRDB)]
    Store --> Log[Action log<br>HLC + LWW]
    Agent[Agent harness<br>in JavaScriptCore]
  end
  Log <--> Relay[Relay server<br>Postgres]
  Relay <--> Peers[Other members' iPhones]
  Agent -- model calls --> Relay
```

- **Your phone is the source of truth.** The ledger lives in SQLite on the device. Every write appends an action to a log ordered by a hybrid logical clock, and members merge with last-writer-wins. Private ledgers stay on the phone unless you turn on cloud sync; shared ledgers sync their action log through the relay. GPS tracks live in a separate on-device store and never enter the action log.
- **The agent runs on the phone.** `Packages/Harness` is a TypeScript agent (tools, context assembly, memory, compaction) that the app runs in JavaScriptCore, group replies and memory included. With Nyatabi Cloud, the relay only forwards model calls, charges points and checks AI consent.

| AI source | Account and quota |
|---|---|
| Nyatabi Cloud (default) | Sign in with Apple; free and Pro tiers; group members can share points |
| [LobeHub](https://lobehub.com) | Your LobeHub quota |
| Local (your own API key) | Debug builds only |

## Repository layout

```text
App/                 iOS app: Screen/<flow> (entry screens), Features/<domain> (views, state, services),
                     Share, Widget and Location Push extensions, App Clip, tests
Packages/LedgerKit/  Swift package: domain models, persistence (GRDB, stats, export, backup), sync
Packages/AgentSDK/   Swift client for the on-device agent; Runtime/ is the JavaScriptCore host
Packages/Harness/    TypeScript agent harness, scenes, tools, prompts and evals
Server/              Relay and cloud server (Node.js + Postgres), deployed on Railway
Admin/               Admin console for accounts and billing
scripts/             Localization checks and end-to-end runners
docs/                Product, technical and design specs
```

## Building from source

### Prerequisites

- Xcode 27 with the iOS 26 SDK
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- [SwiftLint](https://github.com/realm/SwiftLint): `brew install swiftlint`
- Node.js 24 with Corepack (`corepack enable`); the workspace uses pnpm 12
- Docker, to run the server locally

### The app

```bash
git clone https://github.com/musubicho/Nyatabi.git
cd Nyatabi
git config core.hooksPath .githooks
xcodegen generate
open Nyatabi.xcodeproj
```

The Xcode project is generated from `project.yml` and is not checked in; edit `project.yml`, not the project. Before each build, Xcode runs `Packages/AgentSDK/Runtime/build-for-xcode.sh`, which installs the pnpm workspace and bundles the harness into the app's `agent.js`.

> [!IMPORTANT]
> The app uses iCloud, Keychain sharing, App Groups and push, so it has to be signed. Under your own Apple account, change `DEVELOPMENT_TEAM`, the bundle identifiers and the iCloud container in `project.yml`, then run `xcodegen generate` again. Sign in with Apple against the hosted server only accepts the official bundle identifier, so a build under your own identifier needs the local server below.

### Build variants

| Scheme | Installs as | Server |
|---|---|---|
| Nyatabi (Release / Debug) | `dev.innei.musubicho` | `api.nyatabi.app` |
| NyatabiQA | `dev.innei.musubicho.qa` | `api.nyatabi.app` |
| NyatabiDev | `dev.innei.musubicho.dev`, alongside the others | `DEV_RELAY_URL` in `project.yml` |

NyatabiDev is the one to start with. It has no extensions or push, uses its own URL scheme (`nyatabi-dev`) so invites stay inside Dev, and runs with the StoreKit configuration in `App/Tests/Nyatabi.storekit` for testing purchases. Point `DEV_RELAY_URL` at your machine, for example `http://<your-mac>.local:3000`. In Debug, TestFlight and Dev builds the Developer settings screen or the `-relayBaseURL <url>` launch argument can also switch servers.

### The server

See [Server/README.md](Server/README.md) for every variable. The short version:

```bash
pnpm install
cd Server
docker compose up -d --wait          # Postgres and a local S3 store
cp .env.example .env                 # fill in every variable; the server refuses placeholders
MIGRATIONS_DIR=drizzle pnpm exec vite-node src/migrate.ts
pnpm account:seed-dev                # test users neko, 小王 and 小李; prints lines to add to .env
pnpm dev
```

The Dev login screen signs in as one of the seeded users with a tap. neko has unlimited AI use; 小王 and 小李 are regular users for testing the paywall. StoreKit test purchases need `BILLING_ACCEPT_XCODE=true`, which the server refuses in production.

## Development

### Tests

```bash
xcodebuild -project Nyatabi.xcodeproj -scheme Nyatabi \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test   # app and LedgerKit
pnpm test && pnpm check                                          # harness, runtime and server
scripts/sim-e2e.sh NyatabiUITests/FirstLaunchUITests             # UI tests against a local server
```

AI evals live in `Packages/Harness/evals/`, and every run keeps its script and results in the repository. See the [evals README](Packages/Harness/evals/README.md).

### Localization

English is the source language; Japanese and Simplified Chinese are translations in String Catalogs. Write English in code, build, then run:

```bash
scripts/check-l10n.sh --sync   # pull new keys into each Localizable.xcstrings
scripts/check-l10n.sh          # report missing ja / zh-Hans translations and stray CJK literals
```

Repeat until it prints `l10n ok`.

## Contributing

Issues and pull requests are welcome. The most useful thing you can bring is something that went wrong on a real trip: what you were doing, where, and what you expected. Screenshots help a lot.

Before sending code, read [AGENTS.md](AGENTS.md). It holds the rules this repository is built by, for people and coding agents alike. The ones that matter most:

- **People on older versions exist.** Changes to the sync protocol, table layout, stored values or action format keep their data and devices working. Move local data with a new migration; never edit one that has shipped.
- **Linear history.** Rebase, don't merge.
- **UIKit shells.** Every screen is a `UIViewController`; AGENTS.md says when the content inside should be UIKit or SwiftUI.
- **Checks.** The pre-commit hook runs SwiftLint on staged Swift files. Run `pnpm test && pnpm check` for TypeScript changes, and the localization check for any new copy.
- **Icons** come from a separate icon workshop. Ask in an issue rather than adding an SF Symbol.

## Documentation

> [!TIP]
> Most design documents are written in Chinese.

- [Roadmap](ROADMAP.md)
- [Product spec](docs/product/product-spec-v0.2.md) and [technical spec](docs/technical/technical-spec-v0.1.md)
- Architecture: [cloud](docs/superpowers/specs/2026-09-29-cloud-architecture.md), [collaboration](docs/superpowers/specs/2026-09-28-collaboration-architecture.md), [local schema](docs/superpowers/specs/2026-09-23-local-schema-design.md), [optional cloud sync](docs/superpowers/specs/2026-10-07-ledger-cloud-sync-design.md)
- Travel: [journey](docs/superpowers/specs/2026-09-30-journey-plan-design.md), [map](docs/superpowers/specs/2026-10-04-journey-map-design.md), [footprint](docs/superpowers/specs/2026-10-07-footprint-design.md)
- [Swift Agent SDK](docs/technical/swift-agent-sdk.md)
- Every design spec: [docs/superpowers/specs](docs/superpowers/specs/)

## License

[AGPL-3.0](LICENSE). If you run a modified server for other people, its source has to be available to them too.
