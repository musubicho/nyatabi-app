# 03 · AI 不可用与就地登录

日期：2026-10-01。状态：待评审。
上游：[整体操作链路调整（总 spec）](../2026-10-01-app-flow-design.md) 第 5 节「AI 不可用」、第 3 节原则 3。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）。「现状与提议」页的「② 第一句话」「B 就地登录」，「目标流程」页「① 起念 → 建好旅行」第 1、2 屏。

## 1. 目标

没登录（或没配好 AI 来源）时：

- 打字之前就知道 AI 要登录，并且能一键登录。
- 用户发出的那句话不丢，登录成功后自动发出，直接进对话。
- 不想登录也能继续：每个入口都有「先自己填」的手动去处。
- 不再出现「暂时无法完成」「发送失败」「小票已保存，暂时无法识别」这类通用弹窗来表达「需要登录」。其他错误（网络、额度、服务端）保持现状。

## 2. 已确认决策（本子 spec 新增）

| 问题 | 决策 |
|---|---|
| 提示放哪 | 复用输入框已有的 notice 行（`ChatComposerView` 输入框上方那一行），加一个右侧「登录」胶囊。不新建视图。 |
| 登录界面 | 一张 SwiftUI 面板 `AISignInPanel`：在首屏、账本页、对话页以 medium detent 的 sheet 弹出；在新建表单和 Plan 表单里以内联卡片出现在 AI 回复的位置，不叠第二层 sheet。 |
| 登录方式 | Sign in with Apple（复用 `AppleSignInButton`）+「用 LobeHub 账号」（复用 `LobeHubAccount.signIn()` 的 Device Flow）。 |
| 原话 | 文字留在原输入框里（现在发送失败就不清空），登录成功后由入口重新调用自己的发送。面板里只展示这句话，不自己保存。 |
| 可用性 | 用可观察的值计算，UIKit 页面在 iOS 26 的 `updateProperties()` 里读，登录状态一变提示行自动消失。 |
| Debug 本地 AI | `AISource.current == .local`（只在 Debug）时不弹面板，保持现在跳本地 AI 设置。 |
| 额度用完 | 不在范围内，保持现有 quota notice 和 Pro 购买页。 |

## 3. 现状

- 可用性：`AISource.current`（`App/Sources/Screen/Chat/AISource.swift:23-31`）和 `unavailableReason`（`:39-45`）直接读 Keychain 的 session token 和 `LobeHub.client.isSignedIn`，不可观察。「去设置」统一走 `settingsController()`（`:47-52`）。
- `ChatSession.send` / `recognizeReceipt` 等在不可用时抛 `ChatSessionError.unavailable(reason)`（`ChatSession.swift:99`、`:110`、`:125`）。
- 首屏输入框：`bindComposer` 把 `notice` 清空、`isEnabled = true`（`LedgerListViewController+Composer.swift:41-42`），发送失败后 `reclaimComposer()` 并弹「暂时无法完成」+「去设置」（`:80-83`，弹窗在 `LedgerListViewController.swift:193-201`）。文字留在输入框里。
- 账本页输入框：同样清空 notice（`LedgerViewController.swift:339-340`），失败弹「发送失败」+「去设置」（`:364-373`）。
- 小票：拍完后只有可用时才自动识别（`Receipt/ReceiptCapture.swift:61`）；手动点「识别」失败弹「小票已保存，暂时无法识别」+「去设置」（`LedgerViewController.swift:281-294`）。
- 对话页：`refreshProviderState` 在不可用时把 notice 设成原因并禁用输入框（`ChatViewController+Provider.swift:30-33`），点 notice 进设置（`ChatViewController.swift:143`、`ChatViewController+Provider.swift:6-15`）；发送失败弹「发送失败」（`ChatViewController.swift:159-170`）。
- 新建账本表单与 Plan 表单共用 `FormAssistant`，不可用时把「登录后使用 AI 助手；你也可以直接填写表单。」当作 AI 回复（`CreateLedgerAssistant.swift:40-43`）。Plan 表单把回复显示成输入框上方的灰字（`Plan/PlanAssistant.swift:33-35`、`PlanFormView.swift:98-100`）。
- 登录：`AccountModel.shared`（`Account/AccountModel.swift:13`、`:22-31`）与 `LobeHubAccount.shared`（`Chat/LobeHub.swift:77-88`）都是 `@Observable`；Apple 按钮是 `AppleSignInButton`（`Account/AccountSection.swift:107-117`）；LobeHub 的验证页 sheet 挂在 `AIAssistantSection`（`Account/AIAssistantSection.swift:35`、`:53-55`）。
- 输入框 notice 行：`ChatComposerView.notice` / `onNoticeTap`（`ChatComposerView.swift:81`、`:88`、`:142-148`、`:175-179`、`:297-300`），文字用 tint 色，点整行触发。

## 4. 设计

### 4.1 可用性

`AISource.unavailableReason` 的判断改为读可观察的值：云端看 `AccountModel.shared.isSignedIn`，LobeHub 看 `LobeHubAccount.shared.isSignedIn`；`AISource.current` 同理。Keychain 仍是这两个属性的来源，不重复读。新增：

```swift
static var needsSignIn: Bool   // unavailableReason != nil 且 current != .local
```

所有「要不要弹面板」的判断都用 `needsSignIn`。`.local` 未配置时保留现状（Debug 专用）。

UIKit 页面（首屏、账本页、对话页）把设置提示行的代码放进 `updateProperties()`，iOS 26 会追踪其中读到的 `@Observable` 属性，登录完成后自动重跑。

### 4.2 提示行

`ChatComposerView` 增加 `noticeAction: String?`：有值时 notice 行右侧画一个深色胶囊（文字 `noticeAction`），整行仍然走 `onNoticeTap`。notice 行样式改为卡片底（`cardBackground`、圆角 `Spacing.radius`），左侧 `sparkles` 符号用 accent。现有 quota notice 不传 `noticeAction`，样式不变。

各页的提示文字：

| 页面 | 条件 | 文字 |
|---|---|---|
| 首屏 | `needsSignIn` | 目标是旅行或「新旅行」：「登录后，AI 帮你排行程、记账 · 每月有免费额度」；目标是账本：「登录后，AI 帮你记账 · 每月有免费额度」 |
| 账本页 | `needsSignIn` 且非只读 | 旅行：同首屏旅行；账本：同首屏账本 |
| 对话页 | `needsSignIn` | 「登录后继续和 AI 对话 · 每月有免费额度」 |

`noticeAction` 都是「登录」，点了打开全屏明信片（09 §4.4 的入口表，2026-10-02 改）。输入框保持可编辑、可发送（对话页不再 `isEnabled = false`，只在额度用完时禁用）。

### 4.3 `AISignInPanel`

新文件 `App/Sources/Screen/Account/AISignInPanel.swift`，SwiftUI：

```swift
struct AISignInPanel: View {
    enum Context { case compose(String?), receipt, form }
    var context: Context
    var onManual: (() -> Void)?   // nil 时不显示「先自己填」
    var onSignedIn: () -> Void
}
```

内容自上而下：

1. 标题：`compose` →「登录后，AI 接着帮你」；`receipt` →「小票已保存，登录后马上识别」；`form` →「登录后，AI 帮你填」。
2. `compose` 且有原话时：一张卡片显示原话，下方小字「这句话已经留着，登录后自动发出」。
3. 两行说明（✓ 用 `Color.matcha`）：「每月有免费额度」「换手机登录，旅行和账都还在」。
4. `AppleSignInButton()`。
5. 一行：左「用 LobeHub 账号」（accent，调 `LobeHubAccount.shared.signIn()`），右「先自己填」（secondary，`onManual` 为 nil 时不显示）。
6. `AccountModel.shared.message` / `LobeHubAccount.shared.message` 有值时用红字显示在按钮下方。

行为：

- `.onChange(of: account.isSignedIn || lobehub.isSignedIn)` 变成 true 时调 `onSignedIn()`。
- LobeHub 的验证页 sheet：把 `AIAssistantSection.swift:53-55` 那个 `.sheet` 抽成 `View.lobeHubVerificationSheet()` 修饰符，设置页和面板都用它。
- `AccountModel.isBusy` 时整块 `.disabled`，Apple 按钮上已有 `ProgressView`。

弹出方式：UIKit 页面用 `UIHostingController(rootView:)`，`sheetPresentationController?.detents = [.medium()]`，背景 `pageBackground`。表单里直接内联这个 View（见 4.5）。

### 4.4 各入口

原则：入口在调用 `send` / `recognizeReceipt` 之前先判断 `AISource.needsSignIn`，命中就弹面板，不再走「抛错 → 弹窗」。`ChatSession` 里的 `unavailable` 抛错保留作为兜底。

| 入口 | 命中时 | `onSignedIn` | 「先自己填」 |
|---|---|---|---|
| 首屏输入框（`+Composer.swift:61-84`） | 不移动输入框，不 push 对话页，弹 `compose(text)` | 关面板，再调一次 `composer.onSend?(text)` | 目标是旅行或账本：`ExpenseForm.present(from:ledger:)`；目标是「新旅行」：打开新旅行表单（04） |
| 账本页输入框（`LedgerViewController.swift:346-373`） | 同上 | 关面板，再调 `bottomBar.onSend?(text)` | `writeExpense()` |
| 对话页输入框（`ChatViewController.swift:137-140`、`:159-170`） | 弹 `compose(text)`，输入框不清空 | 关面板，`send(text)` 成功后清空输入框 | 无（`onManual = nil`） |
| 拍小票后（`ReceiptCapture.swift:61`） | 小票照常保存，打开小票预览，并弹 `receipt` | 关面板，调 `recognizeReceipt` | `ExpenseForm.present(from:ledger:)`；小票留在列表里保持「待识别」 |
| 小票「识别」按钮（`LedgerViewController.swift:281-294`） | 弹 `receipt` | 同上 | 同上 |
| 新建表单 AI（`CreateLedgerAssistant.swift:40-43`） | 见 4.5 | 自动重发 | 收起对话，回到表单 |
| Plan 表单 AI（`PlanFormView.swift:98-100`） | 见 4.5 | 自动重发 | 收起提示 |

去掉的弹窗：`LedgerListViewController.showError` 的 `offerSettings` 参数和「去设置」按钮（`:193-201`），账本页「发送失败」里的「去设置」（`:368-372`），「小票已保存，暂时无法识别」里的「去设置」（`:281-294`），对话页 `openNotice` 里不可用时进设置的分支（`ChatViewController+Provider.swift:14` 只留给 Debug `.local`）。这些弹窗在其他错误下照常出现。

### 4.5 表单里的内联卡片

`FormAssistant.send` 不可用时不再写一条假回复，改成：

```swift
private(set) var pendingSignIn: (text: String, images: [AgentImage])?
```

`send` 命中 `AISource.needsSignIn` 时只记下 `pendingSignIn` 并追加用户消息，不追加 AI 消息。登录后由视图调 `assistant.resumeAfterSignIn(current:knowsMe:trip:)`，用记下的文字和图片重发，然后清空 `pendingSignIn`。

- 新建表单：对话面板（`CreateLedgerView.swift:195-262`）在 `pendingSignIn != nil` 时，在用户气泡下方放 `AISignInPanel(context: .form, onManual: collapseChat)`。
- Plan 表单：`PlanAssistantBar` 的回复区（`PlanAssistant.swift:33-35`）在 `pendingSignIn != nil` 时换成紧凑版：一行「登录后，AI 帮你填这一项」+ Apple 按钮 +「用 LobeHub」，不显示两行说明。紧凑版用 `AISignInPanel` 的 `compact: Bool` 参数，不另写视图。

### 4.6 不改的

- `ChatSessionError.unavailable` 和它的文案保留，作为没经过入口判断的兜底。
- 设置页的 AI 来源区（`AIAssistantSection`）保持现状。
- 对话页额度用完的 notice、Pro 购买页。

## 5. 文案

| 位置 | 文案 |
|---|---|
| 提示行（首屏、账本页） | 登录后用 AI · 每月有免费额度 |
| 提示行（对话页） | 登录后继续对话 · 每月有免费额度 |
| 提示行按钮 | 登录 |
| 面板标题 | 登录后，AI 接着帮你 / 小票已保存，登录后马上识别 / 登录后，AI 帮你填 |
| 原话说明 | 这句话已经留着，登录后自动发出 |
| 说明 | 每月有免费额度；换手机登录，旅行和账都还在 |
| 次要按钮 | 用 LobeHub 账号；先自己填 |
| Plan 表单紧凑版 | 登录后，AI 帮你填这一项 |

## 5a. 提示行样式（2026-10-01 改，画布「登录入口」L5 方案 B）

提示行改成一行 Liquid Glass 胶囊，和输入框等高（44pt），材质与 chip、＋、输入框相同；文字一律 `.label`，不跟页面 tint；左侧 ✦ 朱色，右侧黑色「登录」胶囊。首屏、账本页、对话页完全一样。额度用完的提示用同一个胶囊容器，不放按钮。取代 §4.2 的卡片底样式和 §4.2 表里按旅行 / 账本区分的文字。

## 6. 测试

- 单元：`AISource.needsSignIn` 在四种组合下的值（都没登录、只 Apple、只 LobeHub、都登录）；Debug `.local` 不算 `needsSignIn`。
- 单元：`FormAssistant` 在 `needsSignIn` 时只记 `pendingSignIn`、不追加 AI 消息；`resumeAfterSignIn` 用原文字重发并清空。
- XCUITest（Release、全新安装，总 spec 第 9 节路径 3）：
  - 首屏能看到提示行「登录」；输入一句话发送 → 出现面板，原话可见 → 点「先自己填」打开新旅行表单。
  - 账本页输入一句话发送 → 面板 →「先自己填」打开记一笔表单。
  - 拍小票（相册导入）→ 小票预览 + 面板 →「先自己填」→ 小票在列表里仍是「待识别」。
- 真机 `CloudE2E` 补一条（总 spec 第 9 节）：面板里 Apple 登录 → 自动发出原话 → 对话页出现回复。
- 手动：LobeHub Device Flow 从面板登录一次，验证 Safari 页关闭后自动发出。

## 7. 实现顺序

1. `AISource` 可观察化 + `needsSignIn` + 单元测试。
2. `ChatComposerView.noticeAction` 与卡片样式。
3. `AISignInPanel`（含 compact）与 `lobeHubVerificationSheet()` 抽取。
4. 首屏、账本页、对话页接入：提示行、发送前判断、去掉「去设置」分支。
5. 小票两个入口。
6. `FormAssistant.pendingSignIn` 与两个表单的内联卡片。
7. XCUITest。

## 8. 不做

- 免登录 AI 试用、额度调整（总 spec 第 10 节）。
- 手动记账时关联已保存的小票（「先自己填」后小票仍是待识别，之后登录可再识别）。
- 额度用完、网络错误等其他错误的展示方式。

## 9. 待定

无。
