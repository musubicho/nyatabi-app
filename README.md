# Musubicho

AI 协同记账 / AA 分账 App。

已确定：UIKit、iOS 26.0+、iPhone only、遵循 Apple HIG、Local First。
未来协同面向 Web + Apple；开发阶段使用用户自己的 AI API Key。
当前优先本地持久化与本地计算；V1 支持本地 Export As / Save As；CRDT、持续同步和业务服务器后置。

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

- `App/`：App target（`dev.innei.musubicho`，iOS 26.0+，iPhone only，Swift 6）
  - `Sources/Application/`：App 入口、Scene、共享服务
  - `Sources/Screen/` 下的 `Ledger/`、`Activity/`、`Expense/`、`Chat/`、`Map/`：按功能组织页面及配套逻辑
  - `Sources/Shared/`：跨页面共用的样式与 UI 工具
  - `Sources/Screen/Debug/`：调试页面与种子数据
- `Packages/LedgerKit/`：本地 Swift Package，当前只有 `LedgerDomain`

- [Roadmap：从账本演进到 AI Travel OS](ROADMAP.md)
- [产品 Spec v0.2](docs/product/product-spec-v0.2.md)
- [技术 Spec v0.1 讨论稿](docs/technical/technical-spec-v0.1.md)
- [本地数据模型 Spec](docs/superpowers/specs/2026-09-23-local-schema-design.md)
- [小票凭证数据模型建议](docs/technical/receipt-data-model.md)
- [分阶段 todo](docs/technical/todo.md)
- [Local First 选型研究](docs/research/local-first-ios.md)
- [开源 Expense 项目与表结构研究](docs/research/expense-schema-comparison.md)

技术讨论稿中的建议不代表已确认的技术决策。
