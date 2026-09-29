# AgentSDK

Swift 6 Agent SDK，公开模块为 `AgentClient`。支持 iOS 26 / macOS 26。

- `AgentSession`：prompt、continue、cancel、close，以及版本化快照。
- `AgentTool`：Codable 参数、异步执行、可恢复的业务错误。
- `AgentHooks`：上下文变换、工具执行前后处理、停止策略、下一回合配置、事件观察；按数组顺序组合。
- `AgentEvent`：类型化消息、文本增量、工具和终态事件。
- `checkpoint`：可等待的持久化屏障，保存成功后才继续工具调用。

包不依赖账本业务、GRDB 或 UIKit。Pi 和 JavaScriptCore 属于内部实现。运行时 TypeScript 在本包的 `Runtime` 目录，Agent 会话、工具与上下文管道来自 `Packages/Harness`，由仓库的 Xcode 前置步骤打包成脚本，业务代码不传脚本路径。

```swift
import AgentClient
import Foundation

let session = try AgentSession(configuration: AgentConfiguration(
    systemPrompt: "你是业务助手。",
    model: AgentModel(id: "your-model", api: .openAI,
                      baseURL: URL(string: "https://your-provider.example/v1")!),
    apiKey: key
), onEvent: { event in
    if case .textDelta(_, let text) = event.kind { print(text, terminator: "") }
})
let result = try await session.prompt("你好")
await session.close()
```

功能组合直接使用 `tools: [AgentTool]` 和 `hooks: [AgentHooks]`，不需要 Plugin 基类。完整接口语义、组合示例及当前能力边界见仓库的 `docs/technical/swift-agent-sdk.md`。

维护者修改 TypeScript 后构建 App，Xcode 会在编译本包前更新包内运行时。单独验证时在 `Runtime` 执行 `corepack pnpm run build`，再执行 `python3 verification/run.py`。发布前需一并保留第三方许可，并确定本库的开源许可证；当前未发布。
