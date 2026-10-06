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
- **Say it or snap it.** Tell the assistant what happened, or show it a receipt or a booking, and it drafts the expense or plan for you to confirm. Every screen has its own AI entry, not just a chat tab.
- **Fair splits in any currency.** Split equally, by amount, by item, or treat someone. Balances and settlement are computed on the device.
- **Together, offline.** The ledger lives in SQLite on your iPhone. Friends join with a link or by touching iPhones, and changes sync through a lightweight relay.
- **Daily ledgers too.** Housemates and family can keep a monthly shared ledger without any travel features.
- **Pro.** More ledgers, photo recognition, Excel export and iCloud backups.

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
  Relay --- Cloud[Cloud agent]
```

- **Local first.** The device database is the source of truth. Every write appends an action to a log ordered by a hybrid logical clock; members merge with last-writer-wins. The relay only forwards actions and keeps a read-only replica for the cloud agent.
- **One agent harness, two places to run it.** `Packages/Harness` is a TypeScript agent (tools, context pipeline, memory, compaction). The server runs it for Nyatabi Cloud; the app runs the same bundle in JavaScriptCore when the user connects LobeHub.

| AI source | Runs on | Account and quota |
|---|---|---|
| Nyatabi Cloud (default) | Server | Sign in with Apple; free and Pro tiers |
| LobeHub | Device | The user's LobeHub quota |
| Own API key | Device | Debug builds only |

## Repository layout

```text
App/                 iOS app: Application (entry, scenes, services), Screen/<flow> (presented entry screens), Features/<domain> (their views, state and services), Shared, Resources, Tests, UITests
Packages/LedgerKit/  Swift package: LedgerDomain (models, money, categories), LedgerPersistence (GRDB, stats, export, backup), LedgerSync (relay, cloud chat)
Packages/AgentSDK/   Swift client for the on-device agent; Runtime/ is the JavaScriptCore host in TypeScript
Packages/Harness/    TypeScript agent harness shared by device and server, plus evals
Server/              Relay and cloud server (Tsuki + Postgres)
scripts/             Localization checks and end-to-end runners
docs/                Product, technical and design specs
```

## Getting started

### Prerequisites

- Xcode 27 with the iOS 26 SDK
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- Node.js 24 with Corepack (`corepack enable`); the workspace uses pnpm 12

### Build the app

```bash
git clone git@github.com:nyatabi/Nyatabi.git
cd Nyatabi
git config core.hooksPath .githooks
xcodegen generate
open Nyatabi.xcodeproj
```

Before building, Xcode runs `Packages/AgentSDK/Runtime/build-for-xcode.sh`, which installs the pnpm workspace and bundles the harness into `agent.js` for the app.

> [!IMPORTANT]
> The app uses iCloud and Keychain entitlements, so it must be signed. To build under your own Apple account, set `DEVELOPMENT_TEAM`, the bundle identifiers and the iCloud container in `project.yml`, then run `xcodegen generate` again. Do not hand-edit `Nyatabi.xcodeproj`.

### Run the server locally

Debug builds talk to `http://localhost:3000`. Start Postgres, the local S3 store and the relay as described in [Server/README.md](Server/README.md):

```bash
pnpm install
cd Server
docker compose up -d --wait
cp .env.example .env   # then fill in every variable; the server refuses placeholders
MIGRATIONS_DIR=drizzle pnpm exec vite-node src/migrate.ts
pnpm dev
```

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
- Architecture: [cloud](docs/superpowers/specs/2026-09-29-cloud-architecture.md), [collaboration](docs/superpowers/specs/2026-09-28-collaboration-architecture.md), [local schema](docs/superpowers/specs/2026-09-23-local-schema-design.md)
- [Swift Agent SDK](docs/technical/swift-agent-sdk.md)
- All design specs: [docs/superpowers/specs](docs/superpowers/specs/)
- Agent and contributor rules: [AGENTS.md](AGENTS.md)
