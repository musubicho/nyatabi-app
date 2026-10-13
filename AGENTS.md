# Agent 须知

## 开发阶段

- App 仍在本地开发，没有需要兼容的旧版本用户。改同步协议、表结构、action 格式时不考虑旧版 App 兼容，不写兼容分支，也不做强制升级。正式上线（App Store）后删掉这一条。

## i18n

- 代码里的文案写英文（String Catalog 源语言 en），zh-Hans 和 ja 是翻译。SwiftUI 的 `Text("…")` 自动提取；其它位置用 `String(localized:)`，LedgerKit 里加 `bundle: .module`。传给 `String` 参数的字面量不会被提取，要自己包 `String(localized:)`。
- 构建后跑 `scripts/check-l10n.sh --sync`：把新 key 同步进各个 `Localizable.xcstrings`，然后报出缺 zh-Hans / ja 翻译的 key 和源码里残留的 CJK 字面量。补完翻译再跑一次，直到输出 `l10n ok`。
- 分类只存 `CategoryPresets` 的 id（`food`、`lodging`…），显示走 `CategoryPresets.displayName(for:)`。
- 发给模型的文字（提示词、工具描述、上下文）用英文；术语和助手名按语言放在 `Packages/Harness/src/prompts/glossary/<language-script>.json`。

## AI eval

- 每个 AI eval（调真实模型的实测、缓存命中测试、准确率对照）都要进 repo：脚本放 `Packages/Harness/evals/`，结果（summary.md + 原始 JSON）放 `Packages/Harness/evals/results/<日期>-<名字>/`，并在 `evals/README.md` 登记。不要只留在临时目录，跑完也不要删。
- 脚本从环境变量读模型（`EVAL_MODEL`、`EVAL_BASE_URL`、`EVAL_API_KEY`，见 `evals/support.ts`），不要写死；summary 里写明日期、模型和完整命令。
- 换模型、改 prompt 或改上下文拼装后，按 `evals/README.md` 复测相关的 eval，新结果另起一个目录，和旧结果对比后再下结论。
- Google Maps Platform 条款禁止存储其内容。调用 Google Maps（Places、Grounding Lite）的 eval 用 `evals/support.ts` 的 `withoutMapsContent` 写原始行：只留 place ID、参数、耗时、用量和通过与否。供应商响应、基于它的模型回复、店名和评分都不落盘、不进 git，summary 也一样；跑的时候在终端里人工核对。

## SwiftLint

- `.githooks/pre-commit` 会对暂存的 `App/`、`Packages/` 下的 Swift 文件跑 SwiftLint，error 拦提交，warning 只提示。改完 Swift 后自己先跑：`swiftlint lint --quiet --force-exclude --baseline .swiftlint-baseline.json <改过的文件>`。
- 报错就改代码。不要重新生成 `.swiftlint-baseline.json`、不要加 `swiftlint:disable`、不要放宽 `.swiftlint.yml` 来过关；确实是规则不合适，先问用户。
- 基线只记存量问题。顺手修掉了存量违规可以留着不管，基线里多余的条目不影响结果。

## UIKit 还是 SwiftUI

- 页面一律是 `UIViewController` 外壳，导航、sheet、bar item 都走 UIKit。外壳里的内容按下面选。
- 只要现在或可预见的将来满足任意一条，就用 UIKit：
  - 长的、会变的滚动内容：聊天、时间线、照片网格、需要 diffable data source 或 cell 复用的集合。
  - 要精确控制交互：可交互转场、自定义滚动行为、跟随键盘、拖放、系统 context menu。
  - 要命令式控制：滚到某处、设第一响应者、调 inset、量布局，或者很多异步来源各自刷新画面的一小块。
  - 会被多处复用、还会继续长的组件（先例：`ChatCardKit` 的聊天卡片）。
  - 发现自己要用 `UIViewRepresentable`、`GeometryReader` / `PreferenceKey` 绕路、`.id()` 强制刷新、或者 introspect 类的库去拿底层 UIKit 视图：这就是信号，直接改 UIKit 写。
- 其余用 SwiftUI：表单和设置页（设置首页、隐私、诊断这类）、状态很少的小视图、Debug 页、UIKit 里只负责画字的叶子视图。
- SwiftUI 页面后来碰到上面任意一条，就整页改成 UIKit，不在 SwiftUI 里叠 hack。

## 图标

- `App/Resources/MusubiIcons.xcassets` 由 icon-workshop 仓库导出，不在这里手改或新画。改图标先在 icon-workshop 改源文件，遵守它的 `docs/icon-guidelines.md`，再同步过来。
- 新 UI 要用图标时，先查 `MusubiIcon.assetName(for:)` 有没有对应的 Musubi 图标。没有就不要直接用 SF Symbol 顶上（系统控件 glyph 和跟在文字里的状态 glyph 除外）：在 icon-workshop 画一个，导出新的 imageset 同步过来，再在 `MusubiIcon.assetNames` 里加映射。拿不准画成什么样，先问用户。
