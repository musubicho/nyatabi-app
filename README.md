# Musubicho

AI 协同记账 / AA 分账 App。

已确定：UIKit、iOS 26.0+、iPhone only、遵循 Apple HIG、Local First。
未来协同面向 Web + Apple，Web 客户端尚未实现。发布版不填 API key：AI 走 Musubicho 云端（Sign in with Apple 账号 + 订阅，Agent 在服务端运行）或 LobeHub 登录（Agent 在设备上运行）；本地 API key 只在 Debug 构建中可用。
账本以本地数据为准，分摊与余额由设备计算；V1 支持本地 Export As / Save As。多人共享通过 Relay 中转 action 日志（HLC + LWW）。服务端 `Server/` 同时提供账号、只读账本副本、云端 Agent 与订阅计费，生产地址 `https://musubicho.innei.dev`，见 [Cloud 总体架构](docs/superpowers/specs/2026-09-29-cloud-architecture.md)。

工程结构：UIKit 负责 App 入口、Scene 与导航；单个页面用 SwiftUI 声明并由 `UIHostingController` 承载。

## 构建

```bash
brew install xcodegen
xcodegen generate
open Musubicho.xcodeproj
```

构建还需要 Node 24。Xcode 会在编译 Swift Package 之前，用 Corepack 按根目录 `package.json` 里的 pnpm 12 和根目录 `pnpm-lock.yaml` 安装依赖（workspace 包含 `Packages/AgentSDK/Runtime` 与 `Packages/Harness`），把包内 TypeScript 打成 `agent.js` 并写入 AgentSDK 资源。设备端使用 JavaScriptCore，不包含 Node。宿主验证方式见 [Runtime](Packages/AgentSDK/Runtime/README.md)。

`Musubicho.xcodeproj` 由 `project.yml` 生成，不入库；改动工程配置改 `project.yml` 后重新生成。
命令行：

日常安装、调试和 UI 验证统一使用 **iPhone 18 Pro / iOS 27.0**（UDID：`2A11521C-A47C-4442-81A6-7C86F87B1E99`）。本机有同名模拟器，使用 UDID 避免选错设备。

```bash
xcodebuild -project Musubicho.xcodeproj -scheme Musubicho -destination 'platform=iOS Simulator,id=2A11521C-A47C-4442-81A6-7C86F87B1E99' build
xcodebuild -project Musubicho.xcodeproj -scheme Musubicho -destination 'platform=iOS Simulator,id=2A11521C-A47C-4442-81A6-7C86F87B1E99' test
```

`CloudE2E` scheme 只跑 `MusubichoUITests`（Cloud 续接与 LobeHub 场景），需要两台真机和本机服务端，由 `scripts/cloud-e2e.sh` 驱动，前置条件见脚本开头。

push 到 `main` 后，`.github/workflows/testflight.yml` 在 self-hosted runner 上 archive 并上传 TestFlight。服务端部署见 [Server](Server/README.md)。

- `App/`：App target（`dev.innei.musubicho`，iOS 26.0+，iPhone only，Swift 6）
  - `Sources/Application/`：App 入口、Scene、共享服务
  - `Sources/Screen/` 下的 `Ledger/`、`Activity/`、`Expense/`、`Chat/`、`Map/`、`Share/`、`Account/`：按功能组织页面及配套逻辑
  - `Sources/Shared/`：跨页面共用的样式与 UI 工具
  - `Sources/Screen/Debug/`：调试页面与种子数据
  - `UITests/`：`MusubichoUITests` target
- `Packages/LedgerKit/`：本地 Swift Package，含 `LedgerDomain`、`LedgerPersistence`（GRDB）、`LedgerSync`（Relay、云端对话与 LobeHub 客户端）
- `Packages/AgentSDK/`：设备端 Agent SDK（`AgentClient`），`Runtime/` 是 JavaScriptCore 宿主的 TypeScript 部分
- `Packages/Harness/`：设备与服务端共用的 TypeScript Agent harness（工具、上下文管道、记忆、压缩）
- `Server/`：Relay 与 Cloud 服务端（Tsuki + Postgres）
- `scripts/`：`cloud-e2e.sh` 真机端到端脚本

`App/Resources/MusubiIcons.xcassets` 是从独立的 `icon-workshop` 导入的圆润 SVG 图标，覆盖全部 24 个消费分类和 7 个行程类型，附带深浅色资源。`App/Sources/Shared/MusubiIcon.swift` 统一处理 SwiftUI 和 UIKit 的图标替换；后续打磨原稿后，从工坊重新导出同名资源即可更新。

- [Roadmap：从账本演进到 AI Travel OS](ROADMAP.md)
- [产品 Spec v0.2](docs/product/product-spec-v0.2.md)
- [技术 Spec v0.1 讨论稿](docs/technical/technical-spec-v0.1.md)
- [Musubicho Cloud 总体架构](docs/superpowers/specs/2026-09-29-cloud-architecture.md)
- [本地数据模型 Spec](docs/superpowers/specs/2026-09-23-local-schema-design.md)
- [小票凭证数据模型建议](docs/technical/receipt-data-model.md)
- [分阶段 todo](docs/technical/todo.md)
- [Local First 选型研究](docs/research/local-first-ios.md)
- [开源 Expense 项目与表结构研究](docs/research/expense-schema-comparison.md)

技术讨论稿中的建议不代表已确认的技术决策。
