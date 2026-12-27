<div align="center">
  <img src="App/Resources/LedgerCat.icon/Assets/musubi-cat.png" alt="Nyatabi" width="128">
  <h1>Nyatabi</h1>
  <p><strong>An AI travel companion for iPhone.</strong><br>Plan the trip, log every expense with a sentence or a photo, and settle up with the people who were there.</p>
  <p>
    <img alt="iOS 26+" src="https://img.shields.io/badge/iOS-26%2B-black?logo=apple">
    <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
    <img alt="Local first" src="https://img.shields.io/badge/local--first-SQLite-3B82F6">
    <img alt="Languages" src="https://img.shields.io/badge/i18n-en%20%C2%B7%20ja%20%C2%B7%20zh--Hans-6B7280">
    <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-blue"></a>
  </p>
</div>

> [!NOTE]
> Nyatabi (にゃ旅 / 喵旅) is in active development and not on the App Store yet. Data formats and the sync protocol still change without migration.

## Features

- **A trip is a journey.** Each day runs from the first morning to the last night. Flights, stays, meals and places sit on the day they happen and on a map, and every expense hangs under the plan it belongs to.
- **Say it, snap it, or share it.** Tell the assistant what happened, show it a receipt or a booking, or share screenshots from Photos. It drafts the expense or plan for you to confirm. Every screen has its own AI entry, not just a chat tab.
- **Fair splits in any currency.** Split equally, by amount, by item, or treat someone. Balances and settlement are computed on the device.
- **On this phone first.** The ledger lives in SQLite on your iPhone. Private books stay there unless you turn on cloud sync. Shared ledgers sync through a lightweight relay; friends join with a link or by touching iPhones.
- **Daily ledgers too.** Housemates and family can keep a monthly shared ledger without any travel features.
- **The days you walked.** During a trip the phone can record a trail, and companions can share where they last were. Afterwards you can replay the route, export a track, and render a recap video.
- **Pro.** Unlimited ledgers you create, extra photo recognition and chat quota, Excel export, iCloud backups, footprint recording, extra replay styles, and recap videos without the watermark.

## How it works

```mermaid
flowchart LR
  subgraph iPhone
    UI[UIKit + SwiftUI] --> Store[(SQLite / GRDB)]
    Store --> Log[Action log<br>HLC + LWW]
    Agent[On-device agent<br>JavaScriptCore]
  end
  Log <--> Relay[Relay server<br>Tsuki + Postgres]
  Relay <--> Peers[Other members' iPhones]
  Agent -- model calls --> Relay
```

- **Local first.** The device database is the source of truth. Every write appends an action to a log ordered by a hybrid logical clock; members merge with last-writer-wins. Cloud sync is off by default for private ledgers. Turning it on — or sharing the ledger — uploads the action log so a new device can restore it. GPS tracks stay in a separate on-device store and never enter the action log.
- **The agent runs on the phone.** `Packages/Harness` is a TypeScript agent (tools, context pipeline, memory, compaction). The app runs it in JavaScriptCore, group chat replies and memory extraction included: it reads the ledger and the group chat from the phone, and posts a group reply through the relay. For Nyatabi Cloud the relay only forwards model calls, charges points and checks AI consent. In a trip group, members can share their points so others can ask the assistant when their own run out.

| AI source | Runs on | Account and quota |
|---|---|---|
| Nyatabi Cloud (default) | Device | Sign in with Apple; free and Pro tiers; group members can share points |
| LobeHub | Device | The user's LobeHub quota |
| Own API key | Device | Debug builds only |

## Repository layout

```text
App/                 iOS app (Application, Screen/<flow>, Features/<domain>), Share and Location Push extensions, Tests
Packages/LedgerKit/  Swift package: LedgerDomain (models), LedgerPersistence (GRDB, stats, export, backup), LedgerSync
Packages/AgentSDK/   Swift client for the on-device agent; Runtime/ is the JavaScriptCore host in TypeScript
Packages/Harness/    TypeScript agent harness shared by device and server, plus evals
Server/              Relay and cloud server (Tsuki + Postgres)
scripts/             Localization checks and end-to-end runners
docs/                Product, technical and design specs
```

`Screen/` holds presented entry screens. `Features/` holds the views, state and services those screens use.

## Getting started

### Prerequisites

- Xcode 27 with the iOS 26 SDK
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- [SwiftLint](https://github.com/realm/SwiftLint): `brew install swiftlint`; the pre-commit hook lints staged Swift files
- Node.js 24 with Corepack (`corepack enable`); the workspace uses pnpm 12

### Build the app

```bash
git clone git@github.com:nyatabi/Nyatabi.git
cd Nyatabi
git config core.hooksPath .githooks
xcodegen generate
open Nyatabi.xcodeproj
```

The Xcode project is generated and gitignored. Before building, Xcode runs `Packages/AgentSDK/Runtime/build-for-xcode.sh`, which installs the pnpm workspace and bundles the harness into `agent.js` for the app.

> [!IMPORTANT]
> The app uses iCloud, Keychain, App Groups and push entitlements, so it must be signed. To build under your own Apple account, set `DEVELOPMENT_TEAM`, the bundle identifiers and the iCloud container in `project.yml`, then run `xcodegen generate` again. Do not hand-edit `Nyatabi.xcodeproj`.

### Run the server locally

| Scheme / config | Installs as | Icon | Server |
|---|---|---|---|
| Nyatabi, Release | `dev.innei.musubicho` | cream | `api.nyatabi.app` |
| Nyatabi, Debug | same app, replaces Release | cream with a grid | `api.nyatabi.app` |
| NyatabiQA | `dev.innei.musubicho.qa` | green | `api.nyatabi.app` |
| NyatabiDev | `dev.innei.musubicho.dev`, next to the others | blue with a grid | `DEV_RELAY_URL` in `project.yml` (`http://inneismac-studio.local:3000`) |

The Developer settings screen or `-relayBaseURL <url>` overrides the server in Debug, TestFlight and Dev builds; a changed server signs the app out of sync on the next launch. Unit tests that pass no server get an unreachable one. The icons come from `swift scripts/make-env-icons.swift`, which derives them from `App/Resources/LedgerCat.icon`.

NyatabiDev talks to the local relay. It has no extensions and no push, and uses its own URL scheme (`nyatabi-dev`) and nearby service so invites stay inside Dev. In-app purchases are tested here: its scheme runs with `App/Tests/Nyatabi.storekit`. Start Postgres, the local S3 store and the relay as described in [Server/README.md](Server/README.md):

```bash
pnpm install
cd Server
docker compose up -d --wait
cp .env.example .env   # then fill in every variable; the server refuses placeholders
MIGRATIONS_DIR=drizzle pnpm exec vite-node src/migrate.ts
pnpm account:seed-dev   # neko / 小王 / 小李; prints the lines to add to .env
pnpm dev
```

The Dev login screen signs in as one of those test users with a tap. neko has unlimited AI use; 小王 and 小李 are regular users for testing the paywall. Purchases from the StoreKit configuration need `BILLING_ACCEPT_XCODE=true`, which the server refuses in production.

## Development

### Tests

```bash
xcodebuild -project Nyatabi.xcodeproj -scheme Nyatabi \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test   # LedgerKit unit tests
pnpm test && pnpm check                                          # Harness, Runtime and Server
scripts/sim-e2e.sh NyatabiUITests/FirstLaunchUITests             # UI tests against a local server
```

AI evals live in `Packages/Harness/evals/`; every run keeps its script and results in the repository. See the [evals README](Packages/Harness/evals/README.md).

### Localization

English is the source language; Japanese and Simplified Chinese are translations in String Catalogs. Write English in code, then after a build run:

```bash
scripts/check-l10n.sh --sync   # pull new keys into each Localizable.xcstrings
scripts/check-l10n.sh          # report missing ja / zh-Hans translations and stray CJK literals
```

Repeat until it prints `l10n ok`. The pre-commit hook in `.githooks` normalizes staged `.xcstrings` files so Xcode re-saves don't produce whole-file diffs.

## Documentation

> [!TIP]
> Most design documents are written in Chinese.

- [Roadmap](ROADMAP.md): from a shared ledger toward a full travel OS
- [Product spec](docs/product/product-spec-v0.2.md) and [technical spec](docs/technical/technical-spec-v0.1.md)
- Architecture: [cloud](docs/superpowers/specs/2026-09-29-cloud-architecture.md), [collaboration](docs/superpowers/specs/2026-09-28-collaboration-architecture.md), [local schema](docs/superpowers/specs/2026-09-23-local-schema-design.md), [optional cloud sync](docs/superpowers/specs/2026-10-07-ledger-cloud-sync-design.md)
- Travel: [journey](docs/superpowers/specs/2026-09-30-journey-plan-design.md), [map](docs/superpowers/specs/2026-10-04-journey-map-design.md), [footprint](docs/superpowers/specs/2026-10-07-footprint-design.md)
- [Swift Agent SDK](docs/technical/swift-agent-sdk.md)
- All design specs: [docs/superpowers/specs](docs/superpowers/specs/)
- Agent and contributor rules: [AGENTS.md](AGENTS.md)
