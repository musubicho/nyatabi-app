# Siri 快捷操作：记账、行程、同伴、集合

日期：2026-10-17

状态：2026-10-17 评审通过，2026-10-18 已实现并在 iPhone 12 上验证。

## 背景和目标

旅途中手经常是占着的：在排队、拿着行李、刚吃完饭。用户想用一句"嘿 Siri"办完几件最常见的事，不用打开 App：

1. 记一笔账：这顿饭花了多少、跟谁吃的、谁付的、后面怎么分
2. 问今天的行程、下一站去哪
3. 问某个同伴或所有同伴现在在哪
4. 在群里 @所有人 问在哪集合，或者把一句话发给所有人

这次只做**没有 Apple Intelligence 的 Siri**（App Intents + App Shortcuts）。Apple Intelligence / Siri AI 下的行为之后单独验证。

## 非目标

- 不让 Siri 接管 App 内的 AI 助手（饭团），也不接 iOS 27 的 Siri Extensions
- 不接 App Schemas：Apple 的 schema 域里没有记账或财务
- 群里的回复 Siri 不念出来，用户自己回 App 看
- 群聊输入框里的"@所有人"选项不做（只有 Siri 发 @所有人）。以后要加可以直接复用这次的 mention 值

## 已验证的事实（2026-10-17，iPhone 12，iOS 27.0.1，无 Apple Intelligence）

一次性试验版在 worktree `../accounting-ios-siri-spike`（分支 `spike/siri-intents`），不合并。

| 测试 | 结果 |
|---|---|
| 触发短语 → Siri 追问 → 说整句话，整句作为 `String` 参数交给 intent | ✅ |
| intent 等 3 秒 / 10 秒再返回结果和卡片 | ✅ |
| intent 等 25 秒再返回 | ❌ Siri 报"出错了，请重试"。Siri 的等待上限在 10 到 25 秒之间 |
| intent 立刻返回卡片，后台继续算，26 秒后 `SnippetIntent.reload()` 刷新卡片 | ✅ |
| 卡片里的 `Button(intent:)` 撤销按钮，点完卡片自动重新渲染 | ✅ |
| 卡片按钮返回 `OpenURLIntent` | ❌ 不会打开 App |
| 卡片按钮的 intent 设 `supportedModes = .foreground(.immediate)`，再 `UIApplication.shared.open(url)` | ✅ 打开 App 并进入对应页 |
| 语音识别错误 | "平分"被识别成"评分" |

由此得到两条约束：
- **任何可能超过约 8 秒的工作，都要先返回卡片，再在后台完成并 `reload()`。**卡片显示期间系统让 App 留在后台运行
- 触发短语里只能带 `AppEntity` / `AppEnum` 类型的参数，而且一句最多一个；任意文字只能由 Siri 追问得到（来源：Apple DTS 论坛回复）

## 交互设计

所有操作都作用在**当前旅行**上，用 `HomePicker.target(...)` 选，和首页、小组件的规则一致。Siri 的对话文字和卡片文字都要有 en / zh-Hans / ja 三种语言。

### 1. 记一笔

- 触发："用喵旅记一笔" / "在喵旅记账"（en、ja 各有对应说法）。Siri 追问"要记什么？"，用户说出整句，例如"和小王小李吃拉面 3000 日元，我付的，平分"
- intent 立刻返回：Siri 说一句短话，比如"正在记"，卡片显示"正在记…"和原话
- 后台把原话交给 AI 拆成一笔账，**直接保存**，不需要确认。然后刷新卡片：金额、币种、分类、付款人、参与人和分法，以及 **撤销**、**修改** 两个按钮
- 撤销：删掉这笔账（走正常的删除和同步），卡片变成"已撤销"
- 修改：把 App 切到前台，打开**这笔账的编辑页**
- 拆不出金额：不保存，卡片显示"没听清金额"，附原话
- 名字对不上账本成员时，**照样保存，只是去掉这个人**，卡片标出"小张不在账本里，没算进去"。不自动新建客人，因为新建的参与人会同步给所有成员。现在 `ExpenseProposal.draft` 遇到不认识的名字会抛出 `unknownMember`，这条路径要改成"去掉并上报"。`expense.ts` 里"consumers/treat/shares/guests 保持为空"的规则也要改，好支持"我付的、和小王小李平分"这类说法
- **卡片被关掉、App 被挂起也要保证记上**：AI 开始拆之前，先把原话写成一个持久化的待处理任务（存在 App 自己的数据目录里，不进同步，不进备份数据集）。App 下次启动或回到前台时接着处理没做完的任务。处理完发一条本地通知："已记：<摘要>"或"没记上：<原因>"，点通知打开这笔账或原话。卡片还在的时候照常 `reload()`，这时不发通知
- AI 要纠正明显的语音识别错误（比如"评分"→"平分"）

### 2. 今天的行程

- 触发："喵旅今天有什么安排"
- Siri 说："今天有 N 项，下一项是 HH:mm 的 <标题>"。今天已经没有了就说下一个有安排的日子
- 卡片按时间列出今天的每一项：时间、标题、地点

### 3. 下一站

- 触发："喵旅下一站去哪"
- 卡片显示下一项的时间、标题、地点名、离用户多远，加一个 **导航** 按钮（打开系统地图）
- 下一项可以在明天或之后，不限于今天

### 4. 同伴在哪

- 触发："喵旅 <同伴> 在哪"（同伴是 `AppEntity`，直接写在短语里），或"喵旅大家在哪"
- **问单个人**：卡片先显示上次已知的位置（地点名、离你多远、更新时间），同时调用 `CompanionLocations.locate`；对方手机会照常收到"某某在查看你的位置"。拿到新位置后 `reload()` 卡片，最多等 30 秒（和现有的 `locateTimeout` 一致）
- **问"大家在哪"**：只显示每个人上次已知的位置和更新时间，不调用 `locate`，免得全群都收到提示
- 对方没有共享位置、在冷却期、或次数用完时，直接说明，用现有的 `LocateResult` 文案
- "大家在哪"列出当前旅行里所有同伴，按更新时间从新到旧排列

### 5. 问集合 / 跟大家说

- "用喵旅问大家在哪集合"：以用户本人身份，往当前旅行的群里发一条 @所有人 的固定文案（zh：`@所有人 一会儿在哪集合？`，按用户语言），卡片同时显示行程里的下一站
- "用喵旅跟大家说"：Siri 追问"要说什么？"，把原话加上 `@所有人` 前缀发出去
- 卡片显示"已发到 <旅行名> 群"，附消息原文
- @所有人 的消息**照常经过群助手的插话判断**（`intervene.consider`），饭团可以根据行程回一个集合建议。@所有人 不算作 @饭团

## 技术方案（已定的部分）

- **框架**：App Intents + `AppShortcutsProvider`，放在主 App target。短语写在 `App/Resources/AppShortcuts.xcstrings`。不用 SiriKit（WWDC26 已标 deprecated）
- **卡片**：每个 intent 返回 `ProvidesDialog & ShowsSnippetIntent`，卡片由 `SnippetIntent` 渲染（SwiftUI 叶子视图，按 design-system 的颜色、字号、按钮规范来）。按钮用 `Button(intent:)`
- **会打开 App 的按钮**（修改、导航之外需要进 App 的）：intent 设 `supportedModes = .foreground(.immediate)`，在 `perform()` 里 `UIApplication.shared.open(<深链>)`，交给 `SceneDelegate` → `WidgetRoute` 路由
- **编辑某一笔账的深链**：现在没有，要新加。打开当前账本后调用 `LedgerViewController.editExpense(id:)`。`WidgetLink` 和小组件共用，扩展时不能改坏小组件已有的链接
- **把话拆成一笔账**：
  - 复用 `HarnessSession.assistLedgerForm(kind: "expense", text:, images: [])` 这个入口，按 `AISource.current` 走云端或 LobeHub，和扫小票一样
  - `scenes/form/expense.ts` 的 prompt 目前默认有小票照片（"If the images are not a receipt…"）。要改成没有图片时按文字记账，并且纠正语音识别错误
  - 返回的 `ExpenseProposal` 用 `proposal.draft(...)` 和 `matchPlan` 转成 `ExpenseDraft` 后直接写入（`insertProposalExpense` 这一层），和扫小票一样**不在 AI 聊天记录里留消息**；`conversationId` 只用于这一轮计费，用户看不到（我定的）
  - 用户还没同意过 AI 隐私授权时（`AIPrivacy`），Siri 没法弹授权窗口：卡片说明原因，并给一个"打开 App"按钮（我定的）
  - 改了 prompt，按 AGENTS.md 在 `Packages/Harness/evals/` 加一个"口述记账"eval（中英日口述句子，包含同音错误），结果放进 `evals/results/<date>-voice-expense/`
- **@所有人**：
  - 新增一个保留的 mention 值，和现有的 `"agent"` 并列
  - 服务端推送时把它展开成所有成员，并且绕过静音，规则和单独 @ 某人一样
  - 新版客户端把它显示成高亮的 @所有人，并算作"提到我"
  - 旧版客户端会丢掉不认识的 id，消息正文里的 `@所有人` 照常以普通文字显示，推送由服务端负责，所以旧版也能收到。这满足 AGENTS.md 的兼容要求，不需要迁移
- **同伴实体**：同伴做成一个 `AppEntity`，数据来自 `CompanionLocations.companions(in:)`，名字用参与人名；当前旅行的成员变化时调用 `updateAppShortcutParameters()`
- **耗时**：记账、同伴定位都用"先返回卡片，后台完成再 `reload()`"的方式。行程查询是纯本地数据，直接返回

## 约束

- **锁**：
  - 当前旅行的账本开了 Face ID 锁（`LedgerAccess` / `LedgerLockPreferences`）时，所有 intent 都不回答，只给"打开 App"按钮，规则和分享扩展一致
  - 账本没加锁时：查今天的行程、查下一站、记一笔，在锁屏上也能用；问同伴位置、问集合、跟大家说，这几项要求先解锁手机（`authenticationPolicy = .requiresAuthentication`）
  - 卡片上的撤销按钮不需要解锁；修改按钮会打开 App，系统本来就要求解锁

- 没登录、没有可用的 AI 来源、或点数不够时，记账卡片说明原因，并提供"打开 App"按钮，不静默失败
- 没有当前旅行、旅行里没有群或同伴时，相应的 intent 直接说明
- 错误用带 code 的错误枚举，后台失败记进诊断导出（见 memory：Diagnosable errors）
- 界面文字英文为源语言，补齐 zh-Hans / ja，跑 `scripts/check-l10n.sh --sync` 到 `l10n ok`。分类显示用 `CategoryPresets.displayName(for:)`
- `AppShortcut(systemImageName:)` 只能用 SF Symbol，这属于系统界面，不在 Musubi 图标规则的范围内

## 留给实现者决定

- intent、实体、卡片视图的文件拆分和命名
- "正在记"阶段 Siri 说的具体文案
- 地点名是用 `Place.name` 还是反向地理编码（同伴位置没有 Place，只能反向编码）
- 距离的计算和显示格式
- 测试方式：intent 逻辑用 AppIntentsTesting 或单元测试；最后在 iPhone 12 上用 Siri 实测一遍
