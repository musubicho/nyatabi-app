# Musubicho

AI 协同记账 App：日常 AA 与多人旅行共用一本账。本地优先——账本以设备上的 SQLite 为准，分摊与余额在本地算；多人协作通过 Relay 中转 action 日志（HLC 排序 + LWW 合并）。Agent 可以用一句对话或一张小票记账、把行程单填进账本、按行程排卡片。

当前 0.1.0，仍在本地开发，未上线。开发期不考虑旧版 App 兼容，详见 [AGENTS.md](AGENTS.md)。

## 已确认的技术决策

| 项 | 决策 |
|---|---|
| UI | UIKit 负责 App 入口、Scene 与导航；单个页面用 SwiftUI 声明，`UIHostingController` 承载，遵循 Apple HIG |
| 平台 | iOS 26.0+、iPhone only、竖屏、Swift 6（strict concurrency complete） |
| 工程 | XcodeGen：`project.yml` 生成 `Musubicho.xcodeproj`，`.xcodeproj` 不入库 |
| 本地数据 | GRDB / SQLite；分类只存 `CategoryPresets` 的 id，显示走 `CategoryPresets.displayName(for:)` |
| 同步 | 追加式 action log，HLC + LWW；服务端从每个实体的最新 action 读当前账本，不另存实体副本 |
| 版本兼容 | 开发期直接改同步协议、表结构与 action 格式，不写兼容分支、不做强制升级；上线后取消这条 |
| i18n | 源码文案写英文（String Catalog 源语言 en），zh-Hans 与 ja 是翻译 |

## AI 运行模式

| 模式 | Agent 运行位置 | 账号与额度 |
|---|---|---|
| Musubicho Cloud（默认） | 服务端（`Server/` + `Packages/Harness`） | Sign in with Apple 账号；云端图片识别张数与 AI 额度按免费 / Pro 分档 |
| LobeHub | 设备端（JavaScriptCore 上的同一份 Harness） | LobeHub 账号额度，不扣 Musubicho 云端额度 |
| 本地 API key | 设备端 | 自己的 key；仅 Debug 构建可用，发布版不提供入口 |

免费与 Pro 的差别是自建账本数量、云端图片张数与云端 AI 额度，明细见 [Pro 权益 spec](docs/superpowers/specs/2026-10-02-pro-entitlements.md)。

## 仓库结构

```
App/                  App target（dev.innei.musubicho）
  Sources/Application/  入口、Scene、共享服务
  Sources/Screen/       按功能分页：Home、Ledger、Expense、Plan、Chat、Receipt、Map、Invite、Account、Debug
  Sources/Shared/       跨页面共用的样式与 UI 工具
  Resources/            字符串目录与 xcassets
  UITests/              MusubichoUITests
Packages/LedgerKit/   本地 Swift Package
  LedgerDomain          实体、金额、分类预设、Plan
  LedgerPersistence     GRDB 存储、统计、导出、小票
  LedgerSync            Relay、云端对话与 LobeHub 客户端
Packages/AgentSDK/    设备端 Agent SDK（公开模块 AgentClient，Runtime/ 是 JavaScriptCore 宿主的 TypeScript）
Packages/Harness/     设备与服务端共用的 TypeScript Agent harness（工具、上下文管道、记忆、压缩）+ evals
Server/               Relay 与 Cloud 服务端（Tsuki + Postgres）
scripts/              构建后校验与端到端脚本
verification/         每个特性的验证证据（截图、UI summary、服务端输出）
docs/                 产品、技术、调研与 spec
```

`App/Resources/MusubiIcons.xcassets` 是从独立的 `icon-workshop` 导入的圆润 SVG 图标，覆盖全部 24 个消费分类和 7 个行程类型，附带深浅色资源。`App/Sources/Shared/MusubiIcon.swift` 统一处理 SwiftUI 和 UIKit 的图标替换；打磨原稿后从工坊按同名导出即可更新。

## 构建

```bash
brew install xcodegen
xcodegen generate
open Musubicho.xcodeproj
```

构建还需要 Xcode 27、Node 24 与 Corepack。Xcode 在编译 Swift Package 之前跑 `Packages/AgentSDK/Runtime/build-for-xcode.sh`：按根 `package.json` 的 pnpm 12 与 `pnpm-lock.yaml` 安装 workspace（`Packages/AgentSDK/Runtime`、`Packages/Harness`、`Server`）依赖，把 Harness 的 TypeScript 打成 `agent.js` 写进 AgentSDK 资源。设备端运行时是 JavaScriptCore，不包含 Node；单独验证运行时见 [Runtime](Packages/AgentSDK/Runtime/README.md)。

工程配置改 `project.yml`，重新 `xcodegen generate`，不要手改 `Musubicho.xcodeproj`。

日常安装、调试和 UI 验证统一使用 **iPhone 18 Pro / iOS 27.0**（UDID `2A11521C-A47C-4442-81A6-7C86F87B1E99`）。本机有同名模拟器，用 UDID 避免选错设备。

```bash
DEST='platform=iOS Simulator,id=2A11521C-A47C-4442-81A6-7C86F87B1E99'
xcodebuild -project Musubicho.xcodeproj -scheme Musubicho -destination "$DEST" build
xcodebuild -project Musubicho.xcodeproj -scheme Musubicho -destination "$DEST" test
```

`Musubicho` scheme 的 test action 只跑 `LedgerKit/LedgerDomainTests`、`LedgerPersistenceTests`、`LedgerSyncTests`；根目录 `pnpm test` / `pnpm check` 跑 TypeScript 侧（Harness、Runtime、Server）。

## i18n

源码文案写英文。SwiftUI 的 `Text("…")` 自动提取；其它位置用 `String(localized:)`，LedgerKit 里加 `bundle: .module`；传给 `String` 参数的字面量要自己包。发给模型的文字用英文，术语与助手名按语言放在 `Packages/Harness/src/prompts/glossary/<language-script>.json`。

新增或改动文案后先构建，再同步并检查，直到输出 `l10n ok`：

```bash
scripts/check-l10n.sh --sync   # 从 DerivedData 的 .stringsdata 同步进各个 Localizable.xcstrings（未构建会报错）
scripts/check-l10n.sh          # 报缺 zh-Hans / ja 翻译的 key 和源码里残留的 CJK 字面量
```

提交时 `.githooks/pre-commit` 会把暂存的 `.xcstrings` 改回规范格式（按码位排序、`": "` 分隔），挡住 Xcode 重存造成的整文件 diff。新 clone 先运行一次 `git config core.hooksPath .githooks`。

## 测试与验证

- **Swift 单测**：`Musubicho` scheme（见上）。
- **模拟器 UI 闭环**：`scripts/sim-e2e.sh <MusubichoUITests/…>` 在 iPhone 18 Pro 模拟器池上跑 `MusubichoUITests`，配本机服务端、全新安装与空钥匙串；`CloudE2E` scheme 只跑 UI 测试。
- **真机端到端**：`scripts/cloud-e2e.sh`（Cloud 续接）、`scripts/lobehub-e2e.sh`（设备端 Agent）、`scripts/memory-e2e.sh`（记忆 v2），需要真机、本机服务端与 `Server/.env.local`，前置条件写在各自脚本开头。
- **AI eval**：脚本放 `Packages/Harness/evals/`，结果（`summary.md` + 原始 JSON）放 `evals/results/<日期>-<名字>/` 并登记到 [evals/README.md](Packages/Harness/evals/README.md)；换模型、改 prompt 或上下文拼装后按需复测。
- **验证证据**：每个特性在 `verification/<主题>/` 留截图、UI summary、服务端输出。

## 发布

push 到 `main` 后 `.github/workflows/testflight.yml` 在 self-hosted runner 上 archive 并上传 TestFlight。服务端部署、环境变量与迁移见 [Server](Server/README.md)，生产地址 `https://musubicho.innei.dev`。

## 文档

- [Roadmap：从账本演进到 AI Travel OS](ROADMAP.md)
- [产品 Spec v0.2](docs/product/product-spec-v0.2.md)
- [技术 Spec v0.1 讨论稿](docs/technical/technical-spec-v0.1.md)
- 设计 spec 目录：[docs/superpowers/specs/](docs/superpowers/specs/)，含 [Cloud 总体架构](docs/superpowers/specs/2026-09-29-cloud-architecture.md)、[本地数据模型](docs/superpowers/specs/2026-09-23-local-schema-design.md)、[多人协同总体架构](docs/superpowers/specs/2026-09-28-collaboration-architecture.md)
- [Swift Agent SDK 接口](docs/technical/swift-agent-sdk.md)、[小票凭证数据模型建议](docs/technical/receipt-data-model.md)、[分阶段 todo](docs/technical/todo.md)
- 调研：[Local First 选型](docs/research/local-first-ios.md)、[开源 Expense 项目与表结构](docs/research/expense-schema-comparison.md)

标为讨论稿或研究的文档只记录当时的建议，不代表已确认的技术决策；已确认的以本文的决策表、`AGENTS.md` 和 spec 为准。
